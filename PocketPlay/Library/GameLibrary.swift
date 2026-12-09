// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import EmuCore
import UIKit

/// Owns the imported games.
///
/// Visible in the Files app under On My iPhone > PocketPlay, so games can be
/// added and saves copied out to other devices or emulators:
///   Documents/ROMs/<Title>.<ext>   the game files
///   Documents/Saves/<Title>.sav    battery saves, same name as the game
///   Documents/States/<Title>/      save states: slot-N.ss with slot-N.png thumbnails
///                                  and slot-N.json notes; slot-0 is the resume point
/// Private, in Application Support/Library:
///   library.json                   the game list
///   Artwork/<uuid>.png             box art
///   Removed/<file name>/           box art of a game whose file was deleted in
///                                  the Files app, kept 30 days in case it comes back
/// Earlier builds kept states privately in Application Support/Library/States/<uuid>/;
/// they're moved on launch.
@MainActor
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [Game] = []
    /// Bumped whenever box art changes, so views reload it.
    @Published private(set) var artworkRevision = 0 {
        // Art changed on disk: drop decoded copies so they're read again.
        didSet { artworkCache.removeAll() }
    }
    /// Decoded covers kept in memory, so the library never blinks while
    /// images are re-read from disk when it redraws.
    private var artworkCache: [UUID: UIImage] = [:]
    private var artworkAttempted = Set<UUID>()

    enum ImportError: LocalizedError {
        case unsupportedFile(String)
        case notAGame(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFile(let name): return "\(name) isn't a .gb, .gbc, .gba, .sfc, .smc, .nds, .3ds, .cci, .cxi, .cia or .3dsx file."
            case .notAGame(let name): return "\(name) doesn't look like a playable game."
            }
        }
    }

    let root: URL       // private app data
    let documents: URL  // shown in the Files app
    var romsFolder: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }
    var savesFolder: URL { documents.appendingPathComponent("Saves", isDirectory: true) }
    var statesFolder: URL { documents.appendingPathComponent("States", isDirectory: true) }
    /// Where earlier builds kept states, by game ID.
    var legacyStatesFolder: URL { root.appendingPathComponent("States", isDirectory: true) }
    var artworkFolder: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    var removedFolder: URL { root.appendingPathComponent("Removed", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("library.json") }
    /// Where save sync keeps what it agreed with each service, so a game that
    /// leaves the library is forgotten there too.
    let syncStateFolder: URL
    /// False in tests: no box art lookups online.
    private let looksUpArtwork: Bool
    /// Games deleted here, which game sync doesn't fetch again.
    let skipList: GameSkipList

    init(root: URL? = nil, documents: URL? = nil, syncStateFolder: URL? = nil, looksUpArtwork: Bool = true,
         skipList: GameSkipList = .standard) {
        let fm = FileManager.default
        self.root = root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        self.documents = documents ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.syncStateFolder = syncStateFolder ?? SyncStateFiles.defaultFolder
        self.looksUpArtwork = looksUpArtwork
        self.skipList = skipList
        for folder in [self.root, romsFolder, savesFolder, statesFolder, artworkFolder] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        load()
        migrateFromPrivateStorage()
        migrateStates()
        pruneRemoved()
        scanForNewGames()
        fetchMissingArtwork()
        computeMissingChecksums()
    }

    // MARK: Paths

    func romURL(for game: Game) -> URL { romsFolder.appendingPathComponent(game.romFileName) }
    /// Battery save named after the game file, which is what most emulators expect.
    func saveURL(for game: Game) -> URL {
        let base = (game.romFileName as NSString).deletingPathExtension
        return savesFolder.appendingPathComponent(base + ".sav")
    }
    /// The game's states, named like its battery save. Created when asked for, so
    /// one deleted in the Files app just means no states.
    func statesFolder(for game: Game) -> URL {
        let url = statesFolderURL(for: game)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The same folder, without creating it.
    func statesFolderURL(for game: Game) -> URL {
        let base = (game.romFileName as NSString).deletingPathExtension
        return statesFolder.appendingPathComponent(base, isDirectory: true)
    }

    // MARK: Import

    /// Copies files picked in the Files app into the library.
    /// Returns messages for files that couldn't be imported.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [String] {
        var problems: [String] = []
        for url in urls {
            do {
                try importFile(url)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        save()
        fetchMissingArtwork()
        computeMissingChecksums()
        return problems
    }

    private func importFile(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        // A game tapped inside our own ROMs folder in the Files app is already
        // in the library; just make sure the list knows about it.
        if url.deletingLastPathComponent().standardizedFileURL.path == romsFolder.standardizedFileURL.path {
            scanForNewGames()
            return
        }
        guard let extensionPlatform = GamePlatform(fileExtension: url.pathExtension) else {
            throw ImportError.unsupportedFile(name)
        }

        let id = UUID()
        let title = url.deletingPathExtension().lastPathComponent
        let fileName = uniqueFileName(base: title, ext: url.pathExtension.lowercased())
        let destination = romsFolder.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: url, to: destination)

        // Ask the core whether it can actually run this file.
        guard emu_detect_platform(destination.path) != EmuPlatformUnknown else {
            try? FileManager.default.removeItem(at: destination)
            throw ImportError.notAGame(name)
        }
        let platform = GamePlatform.detect(romURL: destination) ?? extensionPlatform

        var game = Game(id: id, title: title, platform: platform, romFileName: fileName, dateAdded: Date(), lastPlayed: nil)
        reattachRemoved(to: &game)
        games.append(game)
    }

    // MARK: Editing

    func markPlayed(_ game: Game) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].lastPlayed = Date()
        save()
    }

    func rename(_ game: Game, to title: String) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].title = title
        save()
    }

    func delete(_ game: Game) {
        let fm = FileManager.default
        try? fm.removeItem(at: romURL(for: game))
        // The battery save stays in Saves/ so progress isn't lost by accident.
        try? fm.removeItem(at: statesFolderURL(for: game))
        try? fm.removeItem(at: artworkURL(for: game))
        games.removeAll { $0.id == game.id }
        save()
        forgetInSync([game])
        skipList.add(checksum: game.romChecksum, fileName: game.romFileName)
    }

    /// Adds a game file fetched by game sync: it's moved into ROMs/ (under
    /// another name if that one's taken) with the title it has on the device that sent it.
    func addDownloadedGame(from file: URL, as entry: CloudGame) throws {
        let ext = (entry.romFileName as NSString).pathExtension
        let name = uniqueFileName(base: (entry.romFileName as NSString).deletingPathExtension, ext: ext)
        let destination = romsFolder.appendingPathComponent(name)
        try FileManager.default.moveItem(at: file, to: destination)
        let platform = GamePlatform.detect(romURL: destination) ?? entry.platform
        var game = Game(id: UUID(), title: entry.title, platform: platform, romFileName: name,
                        dateAdded: Date(), lastPlayed: nil, romChecksum: entry.romChecksum)
        reattachRemoved(to: &game)
        game.title = entry.title
        games.append(game)
        save()
        fetchMissingArtwork()
    }

    /// Save sync forgets what it agreed about games that left the library, so
    /// one added back starts afresh instead of looking changed (which would
    /// send a record without its states and delete them on other devices).
    private func forgetInSync(_ removed: [Game]) {
        SyncState.forget(games: removed.map { LibraryCatalog.gameFolder(forSave: saveURL(for: $0)) },
                         inStateFilesIn: syncStateFolder)
    }

    // MARK: Box art

    func artworkURL(for game: Game) -> URL { artworkFolder.appendingPathComponent("\(game.id.uuidString).png") }

    func artwork(for game: Game) -> UIImage? {
        if let cached = artworkCache[game.id] { return cached }
        guard let image = UIImage(contentsOfFile: artworkURL(for: game).path) else { return nil }
        let decoded = image.preparingForDisplay() ?? image
        artworkCache[game.id] = decoded
        return decoded
    }

    /// Games whose art the player removed: automatic lookups leave them alone.
    private static let removedArtworkKey = "artwork.removed"
    /// When a lookup last found nothing, by game: tried again after a week, not every launch.
    private static let artworkMissesKey = "artwork.misses"

    private func artworkRemoved(_ game: Game) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.removedArtworkKey) ?? []).contains(game.id.uuidString)
    }

    private func setArtworkRemoved(_ removed: Bool, for game: Game) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: Self.removedArtworkKey) ?? [])
        if removed { ids.insert(game.id.uuidString) } else { ids.remove(game.id.uuidString) }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: Self.removedArtworkKey)
    }

    private func recentlyMissed(_ game: Game) -> Bool {
        let misses = UserDefaults.standard.dictionary(forKey: Self.artworkMissesKey) as? [String: Double] ?? [:]
        guard let when = misses[game.id.uuidString] else { return false }
        return Date().timeIntervalSince1970 - when < 7 * 24 * 3600
    }

    private func recordLookup(found: Bool, for game: Game) {
        var misses = UserDefaults.standard.dictionary(forKey: Self.artworkMissesKey) as? [String: Double] ?? [:]
        misses[game.id.uuidString] = found ? nil : Date().timeIntervalSince1970
        UserDefaults.standard.set(misses, forKey: Self.artworkMissesKey)
    }

    /// Looks up box art online for games that don't have any yet (once per launch each,
    /// and not for games whose art was removed or that found nothing in the last week).
    func fetchMissingArtwork() {
        guard looksUpArtwork else { return }
        let fm = FileManager.default
        for game in games where !artworkAttempted.contains(game.id) && !fm.fileExists(atPath: artworkURL(for: game).path)
            && !artworkRemoved(game) && !recentlyMissed(game) {
            artworkAttempted.insert(game.id)
            fetchArtwork(for: game, automatic: true)
        }
    }

    /// Looks up box art for one game. Asked for by the player, it also brings back art they removed.
    func fetchArtwork(for game: Game, automatic: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let rom = romURL(for: game), title = game.title, platform = game.platform, destination = artworkURL(for: game)
        if !automatic { setArtworkRemoved(false, for: game) }
        Task {
            let ok = await ArtworkService.shared.fetchArtwork(romURL: rom, title: title, platform: platform,
                                                              destination: destination)
            recordLookup(found: ok, for: game)
            if ok { artworkRevision += 1 }
            completion?(ok)
        }
    }

    func setCustomArtwork(_ data: Data, for game: Game) {
        guard let image = UIImage(data: data), let png = image.pngData() else { return }
        try? png.write(to: artworkURL(for: game), options: .atomic)
        setArtworkRemoved(false, for: game)
        artworkRevision += 1
    }

    func removeArtwork(for game: Game) {
        try? FileManager.default.removeItem(at: artworkURL(for: game))
        setArtworkRemoved(true, for: game)
        artworkRevision += 1
    }

    // MARK: Files app folders

    /// A file name in ROMs/ that doesn't clash with an existing game.
    private func uniqueFileName(base: String, ext: String) -> String {
        let fm = FileManager.default
        let cleaned = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var candidate = "\(cleaned).\(ext)"
        var n = 2
        while fm.fileExists(atPath: romsFolder.appendingPathComponent(candidate).path) {
            candidate = "\(cleaned) (\(n)).\(ext)"
            n += 1
        }
        return candidate
    }

    /// Syncs the list with ROMs/: adds games dropped in through the Files app
    /// and drops entries whose file was deleted there. A dropped game's states
    /// and box art go to Removed/ and come back if its file does.
    func scanForNewGames() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: romsFolder.path) else { return }
        let present = Set(files)
        let dropped = games.filter { !present.contains($0.romFileName) }
        for game in dropped { moveToRemoved(game) }
        games.removeAll { !present.contains($0.romFileName) }
        var changed = !dropped.isEmpty
        let known = Set(games.map(\.romFileName))
        for name in files.sorted() where !known.contains(name) {
            let url = romsFolder.appendingPathComponent(name)
            guard GamePlatform(fileExtension: url.pathExtension) != nil,
                  let platform = GamePlatform.detect(romURL: url) else { continue }
            var game = Game(id: UUID(), title: url.deletingPathExtension().lastPathComponent,
                            platform: platform, romFileName: name, dateAdded: Date(), lastPlayed: nil)
            reattachRemoved(to: &game)
            games.append(game)
            changed = true
        }
        for game in dropped { skipList.add(checksum: game.romChecksum, fileName: game.romFileName) }
        if changed {
            save()
            forgetInSync(dropped)
            fetchMissingArtwork()
            computeMissingChecksums()
        }
    }

    // MARK: Games deleted in the Files app

    /// What's kept of a removed game besides its states folder and art.
    private struct RemovedInfo: Codable {
        var removed: Date
        var title: String
    }

    private static let removedStates = "States", removedArt = "artwork.png", removedInfo = "removed.json"
    /// How long a removed game's art and title are kept.
    static let removedLifetime: TimeInterval = 30 * 24 * 3600

    /// Keeps a game's box art and title in Removed/<file name>/ when its file is
    /// deleted outside the app. Its states stay in Documents/States/, like its
    /// battery save, where the player can see them and they're found again by name.
    private func moveToRemoved(_ game: Game, now: Date = Date()) {
        let fm = FileManager.default
        let art = artworkURL(for: game)
        let hasArt = fm.fileExists(atPath: art.path)
        let renamed = game.title != (game.romFileName as NSString).deletingPathExtension
        guard hasArt || renamed else { return }
        let folder = removedFolder.appendingPathComponent(game.romFileName, isDirectory: true)
        try? fm.removeItem(at: folder)
        do {
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            if hasArt { try fm.moveItem(at: art, to: folder.appendingPathComponent(Self.removedArt)) }
            try JSONEncoder().encode(RemovedInfo(removed: now, title: game.title))
                .write(to: folder.appendingPathComponent(Self.removedInfo), options: .atomic)
        } catch {
            // Nothing better to do: what moved stays in Removed/ until pruned.
        }
    }

    /// A game file that comes back under the same name gets its art and title back
    /// (and states kept here by the build before states moved to the Files app).
    private func reattachRemoved(to game: inout Game) {
        let fm = FileManager.default
        let folder = removedFolder.appendingPathComponent(game.romFileName, isDirectory: true)
        guard fm.fileExists(atPath: folder.path) else { return }
        let states = folder.appendingPathComponent(Self.removedStates, isDirectory: true)
        var keep = false
        if fm.fileExists(atPath: states.path) {
            keep = !Self.mergeFolder(states, into: statesFolderURL(for: game))
        }
        defer { if !keep { try? fm.removeItem(at: folder) } }
        let art = folder.appendingPathComponent(Self.removedArt)
        if fm.fileExists(atPath: art.path) {
            try? fm.moveItem(at: art, to: artworkURL(for: game))
            artworkRevision += 1
        }
        if let data = try? Data(contentsOf: folder.appendingPathComponent(Self.removedInfo)),
           let info = try? JSONDecoder().decode(RemovedInfo.self, from: data) {
            game.title = info.title
        }
    }

    /// Forgets removed games after 30 days.
    func pruneRemoved(now: Date = Date()) {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: removedFolder, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        for folder in folders {
            let info = (try? Data(contentsOf: folder.appendingPathComponent(Self.removedInfo)))
                .flatMap { try? JSONDecoder().decode(RemovedInfo.self, from: $0) }
            let removed = info?.removed
                ?? (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
                ?? .distantPast
            if now.timeIntervalSince(removed) > Self.removedLifetime { try? fm.removeItem(at: folder) }
        }
    }

    // MARK: States from earlier builds

    /// Moves each game's states from private storage (by game ID) to
    /// Documents/States/<Title>/. Files that can't be moved safely stay where
    /// they were and are tried again next launch.
    func migrateStates() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyStatesFolder.path) else { return }
        for game in games {
            let old = legacyStatesFolder.appendingPathComponent(game.id.uuidString, isDirectory: true)
            guard fm.fileExists(atPath: old.path) else { continue }
            _ = Self.mergeFolder(old, into: statesFolderURL(for: game))
        }
        // Folders of games no longer in the library are left alone, as is the folder while anything is in it.
        if (try? fm.contentsOfDirectory(atPath: legacyStatesFolder.path))?.isEmpty == true {
            try? fm.removeItem(at: legacyStatesFolder)
        }
    }

    /// Moves the files in `source` into `destination`, creating it. Each file is
    /// copied, the copy checked against the original, and only then is the
    /// original removed. Where `destination` already has a file of that name, the
    /// newer of the two is kept; an original that's older and different stays in
    /// `source`. Returns true if everything moved (then `source` is removed).
    @discardableResult
    nonisolated static func mergeFolder(_ source: URL, into destination: URL) -> Bool {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: source.path) else { return false }
        do {
            try fm.createDirectory(at: destination, withIntermediateDirectories: true)
        } catch {
            return false
        }
        var allMoved = true
        for name in names {
            let from = source.appendingPathComponent(name), to = destination.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: from.path, isDirectory: &isFolder), !isFolder.boolValue else {
                allMoved = false
                continue
            }
            do {
                let sourceHash = try SaveSyncEngine.sha256(of: from)
                if fm.fileExists(atPath: to.path) {
                    if try SaveSyncEngine.sha256(of: to) != sourceHash {
                        let fromDate = SaveSyncEngine.modified(from) ?? .distantPast
                        let toDate = SaveSyncEngine.modified(to) ?? .distantPast
                        guard fromDate > toDate else {
                            allMoved = false
                            continue
                        }
                        try replaceFile(at: to, with: from)
                    }
                } else {
                    try fm.copyItem(at: from, to: to)
                }
                guard try SaveSyncEngine.sha256(of: to) == sourceHash else {
                    allMoved = false
                    continue
                }
                if let date = SaveSyncEngine.modified(from) {
                    try? fm.setAttributes([.modificationDate: date], ofItemAtPath: to.path)
                }
                try fm.removeItem(at: from)
            } catch {
                allMoved = false
            }
        }
        if allMoved { try? fm.removeItem(at: source) }
        return allMoved
    }

    // MARK: Checksums

    /// Works out the CRC-32 of games that don't have one yet, off the main thread.
    func computeMissingChecksums() {
        let pending = games.filter { $0.romChecksum == nil }.map { ($0.id, romURL(for: $0), $0.platform) }
        guard !pending.isEmpty else { return }
        Task.detached(priority: .utility) {
            var found: [UUID: String] = [:]
            for (id, url, platform) in pending {
                if let checksum = Self.romChecksum(of: url, platform: platform) { found[id] = checksum }
            }
            let checksums = found
            await MainActor.run { self.setChecksums(checksums) }
        }
    }

    func setChecksums(_ found: [UUID: String]) {
        var changed = false
        for index in games.indices where games[index].romChecksum == nil {
            if let checksum = found[games[index].id] {
                games[index].romChecksum = checksum
                changed = true
            }
        }
        if changed { save() }
    }

    /// The same CRC-32 the box art lookup uses (without a SNES copier header), or
    /// of the whole file where that has none (3DS).
    nonisolated static func romChecksum(of url: URL, platform: GamePlatform) -> String? {
        guard let data = try? Data(contentsOf: url, options: .alwaysMapped) else { return nil }
        let crc = ArtworkService.checksum(data, platform: platform) ?? CRC32.checksum(data)
        return String(format: "%08x", crc)
    }

    /// Earlier builds kept games and saves in private storage under UUID names.
    /// Move them into the Files app folders with readable names.
    private func migrateFromPrivateStorage() {
        let fm = FileManager.default
        let oldROMs = root.appendingPathComponent("ROMs", isDirectory: true)
        let oldSaves = root.appendingPathComponent("Saves", isDirectory: true)
        guard fm.fileExists(atPath: oldROMs.path) else { return }
        for index in games.indices {
            let game = games[index]
            let oldROM = oldROMs.appendingPathComponent(game.romFileName)
            guard fm.fileExists(atPath: oldROM.path) else { continue }
            let ext = (game.romFileName as NSString).pathExtension
            let newName = uniqueFileName(base: game.title, ext: ext)
            do {
                try fm.moveItem(at: oldROM, to: romsFolder.appendingPathComponent(newName))
            } catch {
                continue
            }
            games[index].romFileName = newName
            let oldSave = oldSaves.appendingPathComponent("\(game.id.uuidString).sav")
            if fm.fileExists(atPath: oldSave.path) {
                try? fm.moveItem(at: oldSave, to: saveURL(for: games[index]))
            }
        }
        save()
        for folder in [oldROMs, oldSaves] where (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fm.removeItem(at: folder)
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Game].self, from: data) else { return }
        games = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
