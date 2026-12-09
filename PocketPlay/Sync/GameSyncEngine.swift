// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Game sync copies the player's own game files between their own devices,
// through the same iCloud Drive or Google Drive account as their saves. There
// is no catalog of games and nothing is shared between people.
//
// In the cloud, the games folder holds each game file under its file name and
// "games.json", which lists them with their checksum. Devices match games by
// checksum, so a game this device has under another name isn't fetched again.
//
// Game files can be gigabytes: every transfer goes file to file, never through memory.

/// One game in the cloud's list.
struct CloudGame: Codable, Equatable, Identifiable {
    /// CRC-32 of the game file, 8 hex digits: what devices match games by.
    var romChecksum: String
    var title: String
    var platform: GamePlatform
    /// The file's name on the device that sent it.
    var romFileName: String
    /// Its name in the cloud's games folder: usually the same, with " (2)" and so on if that was taken.
    var file: String
    var size: Int64
    /// Checked after every download.
    var sha256: String
    var addedAt: Date
    /// The device that sent it, as named in Save Sync.
    var uploadedBy: String
    /// Set when the player removed it from the cloud: no device sends it again
    /// unless asked to.
    var removedAt: Date?

    var id: String { romChecksum }
}

/// "games.json" in the cloud's games folder.
struct CloudGameIndex: Codable, Equatable {
    var version = 1
    var games: [CloudGame] = []

    static let fileName = "games.json"

    /// Games in the cloud now (not removed).
    var available: [CloudGame] { games.filter { $0.removedAt == nil } }

    func entry(_ checksum: String) -> CloudGame? { games.first { $0.romChecksum == checksum } }

    mutating func set(_ game: CloudGame) {
        games.removeAll { $0.romChecksum == game.romChecksum }
        games.append(game)
        games.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) -> CloudGameIndex? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(CloudGameIndex.self, from: data)
    }
}

/// Where game files are kept: a folder of a sync service, with no subfolders.
protocol GameFileProvider: AnyObject {
    /// Every file in the folder, including ones not on this device yet.
    func listFiles() async throws -> [RemoteSave]
    func remoteFile(at path: String) async throws -> RemoteSave?
    /// Copies `local` into the folder as `path`, reading it from disk as it goes.
    /// `progress` gets the bytes sent so far.
    func uploadFile(_ local: URL, as path: String, replacing existing: RemoteSave?,
                    progress: @escaping (Int64) -> Void) async throws -> RemoteSave
    /// Copies a file to `local`, writing it to disk as it arrives.
    func downloadFile(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws
    /// Removes a file (to the service's bin, where it has one).
    func deleteFile(_ remote: RemoteSave) async throws
}

/// A game on this device, as game sync sees it.
struct LocalGame: Equatable {
    let id: UUID
    let title: String
    let platform: GamePlatform
    let romFileName: String
    let url: URL
    var romChecksum: String?
}

/// The library, as game sync uses it.
protocol GameSyncCatalog {
    func localGames() async -> [LocalGame]
    func setChecksum(_ checksum: String, for game: UUID) async
    /// Moves a downloaded, checked game file into the library.
    func addGame(from file: URL, as entry: CloudGame) async throws
}

/// What's being sent or fetched now, for Save Sync's status line.
struct GameTransferProgress: Equatable {
    enum Direction { case sending, receiving }
    var direction: Direction
    /// 1-based position among this sync's transfers.
    var index: Int
    var count: Int
    var title: String
    var bytes: Int64
    var total: Int64
}

struct GameSyncReport {
    var uploaded: [String] = []
    var downloaded: [String] = []
    /// Games to send or fetch that wait for Wi-Fi.
    var waitingForWiFi: [String] = []
    /// Downloads left out because they'd leave too little free space.
    var noSpace: [String] = []
    /// Title and reason.
    var failed: [(String, String)] = []

    var summary: String? {
        var parts: [String] = []
        if !uploaded.isEmpty { parts.append("sent \(Self.games(uploaded.count))") }
        if !downloaded.isEmpty { parts.append("received \(Self.games(downloaded.count))") }
        if !waitingForWiFi.isEmpty { parts.append("\(Self.games(waitingForWiFi.count)) waiting for Wi-Fi") }
        if !noSpace.isEmpty {
            parts.append("not enough free space for \(noSpace.joined(separator: ", ")) (keeps 1 GB free)")
        }
        for (title, reason) in failed { parts.append("\(title): \(reason)") }
        return parts.isEmpty ? nil : "Games: " + parts.joined(separator: "; ") + "."
    }

    static func games(_ count: Int) -> String { "\(count) game\(count == 1 ? "" : "s")" }
}

/// What this device has chosen not to fetch: games the player deleted here.
/// Entries are "crc:<checksum>", or "file:<file name>" when the checksum wasn't known.
struct GameSkipList {
    let defaults: UserDefaults
    static let key = "gameSync.skipped"
    static let standard = GameSkipList(defaults: .standard)

    var entries: Set<String> { Set(defaults.stringArray(forKey: Self.key) ?? []) }

    func add(checksum: String?, fileName: String) {
        var all = entries
        all.insert(checksum.map { "crc:\($0)" } ?? "file:\(fileName)")
        defaults.set(all.sorted(), forKey: Self.key)
    }

    func remove(_ game: CloudGame) {
        var all = entries
        all.remove("crc:\(game.romChecksum)")
        all.remove("file:\(game.romFileName)")
        defaults.set(all.sorted(), forKey: Self.key)
    }

    static func skips(_ game: CloudGame, in entries: Set<String>) -> Bool {
        entries.contains("crc:\(game.romChecksum)") || entries.contains("file:\(game.romFileName)")
    }
}

struct GameSyncEngine {
    let catalog: GameSyncCatalog
    let provider: GameFileProvider
    /// This device's name, written into the list for games it sends.
    let deviceName: String
    /// Where downloads land before they're checked; on the same volume as the library.
    var scratchFolder = FileManager.default.temporaryDirectory
    /// False on mobile data unless the player allows it: game files then wait for Wi-Fi.
    var transfersAllowed = true
    var skipList: Set<String> = []
    /// Free space on the device, in bytes.
    var freeSpace: () -> Int64? = GameSyncEngine.deviceFreeSpace
    /// A download that would leave less than this free is left for later.
    var minimumFreeSpace: Int64 = 1 << 30
    var progress: (GameTransferProgress) -> Void = { _ in }

    /// Sends games the cloud doesn't have and fetches ones this device doesn't.
    /// Games the player deleted here, or removed from the cloud, are left alone.
    func run(now: Date = Date()) async throws -> GameSyncReport {
        let files = try await provider.listFiles()
        let index = try await readIndex(files.first { $0.name == CloudGameIndex.fileName })
        let locals = await localGamesWithChecksums()
        let here = Set(locals.compactMap(\.romChecksum))

        var seen = Set<String>()
        let toSend = locals.filter { game in
            guard let checksum = game.romChecksum, index.entry(checksum) == nil else { return false }
            return seen.insert(checksum).inserted   // two copies of one game here: send it once
        }
        let toFetch = index.available.filter { !here.contains($0.romChecksum) && !GameSkipList.skips($0, in: skipList) }
        return try await transfer(send: toSend, fetch: toFetch, files: files, now: now)
    }

    /// Fetches one game from the cloud now (the player asked for it).
    func download(_ checksum: String) async throws -> GameSyncReport {
        let files = try await provider.listFiles()
        let index = try await readIndex(files.first { $0.name == CloudGameIndex.fileName })
        guard let entry = index.available.first(where: { $0.romChecksum == checksum }) else {
            throw SyncError.server("That game is no longer in the cloud.")
        }
        return try await transfer(send: [], fetch: [entry], files: files, now: Date())
    }

    /// The cloud's list of games.
    func cloudIndex() async throws -> CloudGameIndex {
        try await readIndex(provider.remoteFile(at: CloudGameIndex.fileName))
    }

    /// Takes a game out of the cloud. Devices that have it keep it, and don't send it back.
    func remove(_ checksum: String, now: Date = Date()) async throws {
        var file: String?
        _ = try await updateIndex { index in
            guard var entry = index.entry(checksum) else { return }
            file = entry.file
            entry.removedAt = now
            index.set(entry)
        }
        if let file, let remote = try await provider.remoteFile(at: file) {
            try await provider.deleteFile(remote)
        }
    }

    /// Lets a game removed from the cloud be sent again by the next sync.
    func allowAgain(_ checksum: String) async throws {
        _ = try await updateIndex { index in
            index.games.removeAll { $0.romChecksum == checksum && $0.removedAt != nil }
        }
    }

    // MARK: Transfers

    private func transfer(send: [LocalGame], fetch: [CloudGame], files: [RemoteSave], now: Date) async throws -> GameSyncReport {
        var report = GameSyncReport()
        guard transfersAllowed else {
            report.waitingForWiFi = send.map(\.title) + fetch.map(\.title)
            return report
        }
        let count = send.count + fetch.count
        var position = 0
        var taken = Set(files.map(\.name))
        for game in send {
            position += 1
            do {
                try await upload(game, position: position, count: count, files: files, taken: &taken, now: now)
                report.uploaded.append(game.title)
            } catch {
                report.failed.append((game.title, error.localizedDescription))
            }
        }
        for entry in fetch {
            position += 1
            if let free = freeSpace(), free - entry.size < minimumFreeSpace {
                report.noSpace.append(entry.title)
                continue
            }
            do {
                try await download(entry, position: position, count: count, files: files)
                report.downloaded.append(entry.title)
            } catch {
                report.failed.append((entry.title, error.localizedDescription))
            }
        }
        return report
    }

    private func upload(_ game: LocalGame, position: Int, count: Int, files: [RemoteSave], taken: inout Set<String>,
                        now: Date) async throws {
        guard let checksum = game.romChecksum else { return }
        let size = Int64((try game.url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
        var state = GameTransferProgress(direction: .sending, index: position, count: count, title: game.title,
                                         bytes: 0, total: size)
        progress(state)
        let sha = try SaveSyncEngine.sha256(of: game.url)
        // The game's own name unless the cloud has another game under it. A file
        // by that name with no entry is left over from a send that stopped part-way.
        let index = try await cloudIndex()
        let named = Set(index.games.map(\.file))
        var name = game.romFileName
        if named.contains(name) || name == CloudGameIndex.fileName {
            name = Self.unusedName(game.romFileName, among: named.union(taken))
        }
        taken.insert(name)
        let existing = files.first { $0.name == name }
        let report = progress
        _ = try await provider.uploadFile(game.url, as: name, replacing: existing) { bytes in
            state.bytes = bytes
            report(state)
        }
        let entry = CloudGame(romChecksum: checksum, title: game.title, platform: game.platform,
                              romFileName: game.romFileName, file: name, size: size, sha256: sha,
                              addedAt: now, uploadedBy: deviceName)
        _ = try await updateIndex { index in
            // Another device may have sent the same game meanwhile: keep theirs.
            if index.entry(checksum) == nil { index.set(entry) }
        }
    }

    private func download(_ entry: CloudGame, position: Int, count: Int, files: [RemoteSave]) async throws {
        guard let remote = files.first(where: { $0.name == entry.file }) else {
            throw SyncError.server("its file is missing from the cloud")
        }
        var state = GameTransferProgress(direction: .receiving, index: position, count: count, title: entry.title,
                                         bytes: 0, total: entry.size)
        progress(state)
        try FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
        let temp = scratchFolder.appendingPathComponent("game-\(UUID().uuidString).download")
        defer { try? FileManager.default.removeItem(at: temp) }
        let report = progress
        try await provider.downloadFile(remote, to: temp) { bytes in
            state.bytes = bytes
            report(state)
        }
        guard try SaveSyncEngine.sha256(of: temp) == entry.sha256 else {
            throw SyncError.server("the downloaded file didn't match, so it wasn't added")
        }
        try await catalog.addGame(from: temp, as: entry)
    }

    // MARK: The list

    private func readIndex(_ file: RemoteSave?) async throws -> CloudGameIndex {
        guard let file else { return CloudGameIndex() }
        let url = scratchFolder.appendingPathComponent("games-\(UUID().uuidString).json")
        try FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: url) }
        try await provider.downloadFile(file, to: url) { _ in }
        guard let index = CloudGameIndex.decode(try Data(contentsOf: url)) else {
            throw SyncError.server("The cloud's list of games couldn't be read.")
        }
        return index
    }

    /// Changes the list, written over only if no other device changed it since
    /// it was read; otherwise read again and the change made again.
    @discardableResult
    private func updateIndex(_ change: (inout CloudGameIndex) -> Void) async throws -> CloudGameIndex {
        try FileManager.default.createDirectory(at: scratchFolder, withIntermediateDirectories: true)
        for _ in 0..<5 {
            let current = try await provider.remoteFile(at: CloudGameIndex.fileName)
            var index = try await readIndex(current)
            change(&index)
            let url = scratchFolder.appendingPathComponent("games-\(UUID().uuidString).json")
            try index.encoded().write(to: url)
            defer { try? FileManager.default.removeItem(at: url) }
            let now = try await provider.remoteFile(at: CloudGameIndex.fileName)
            guard now?.revision == current?.revision else { continue }
            _ = try await provider.uploadFile(url, as: CloudGameIndex.fileName, replacing: current) { _ in }
            return index
        }
        throw SyncError.server("The cloud's list of games kept changing. Sync again.")
    }

    // MARK: Helpers

    /// Local games, working out checksums the library hasn't got to yet.
    private func localGamesWithChecksums() async -> [LocalGame] {
        var games = await catalog.localGames()
        for index in games.indices where games[index].romChecksum == nil {
            let game = games[index]
            let checksum = await Task.detached(priority: .utility) {
                GameLibrary.romChecksum(of: game.url, platform: game.platform)
            }.value
            if let checksum {
                games[index].romChecksum = checksum
                await catalog.setChecksum(checksum, for: game.id)
            }
        }
        return games
    }

    /// "Name (2).ext", "Name (3).ext"… not in `names`.
    static func unusedName(_ name: String, among names: Set<String>) -> String {
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var number = 2
        var candidate = name
        while names.contains(candidate) || candidate == CloudGameIndex.fileName {
            candidate = "\(stem) (\(number))" + (ext.isEmpty ? "" : "." + ext)
            number += 1
        }
        return candidate
    }

    static func deviceFreeSpace() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }
}

/// The library as game sync sees it.
struct LibraryGameCatalog: GameSyncCatalog {
    let library: GameLibrary

    func localGames() async -> [LocalGame] {
        await MainActor.run {
            library.games.map {
                LocalGame(id: $0.id, title: $0.title, platform: $0.platform, romFileName: $0.romFileName,
                          url: library.romURL(for: $0), romChecksum: $0.romChecksum)
            }
        }
    }

    func setChecksum(_ checksum: String, for game: UUID) async {
        await MainActor.run { library.setChecksums([game: checksum]) }
    }

    func addGame(from file: URL, as entry: CloudGame) async throws {
        try await MainActor.run { try library.addDownloadedGame(from: file, as: entry) }
    }
}
