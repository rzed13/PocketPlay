// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import CryptoKit
import Foundation

/// A file stored by a sync service.
struct RemoteSave {
    /// Path inside the service's PocketPlay folder, e.g. "Pokemon Yellow/States/slot-3.ss".
    let name: String
    let modified: Date
    /// The service's own handle for the file (a Drive file ID or a path).
    let id: String
    /// Changes whenever the file's content changes (Drive's MD5, or date + size for a plain folder).
    let revision: String
    let size: Int64?
}

/// Somewhere save files can be copied to and from. Paths use "/" between folders.
protocol SaveSyncProvider: AnyObject {
    var displayName: String { get }
    /// Every file under the service's PocketPlay folder, in all subfolders.
    func listSaves() async throws -> [RemoteSave]
    /// Uploads `local` to `path`, giving the copy the modified date `modified`, and returns the stored copy.
    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave
    func download(_ remote: RemoteSave, to local: URL) async throws
}

/// The games that take part in sync and where each one's files live on this device.
///
/// In the cloud every game has a folder holding one record: its battery save,
/// its resume point and its save-state slots, plus `manifest.json` naming the
/// version of the record and the device that saved it. Paths inside the
/// record are relative to that folder, e.g. "Pokemon Red.sav",
/// "States/slot-3.ss", "States/resume.png".
protocol SyncCatalog {
    /// Game folder names of the games on this device.
    func games() -> [String]
    /// The record's files on this device that exist now, by path in the record.
    func localFiles(of game: String) -> [String: URL]
    /// Where a file of the record belongs on this device, or nil if it isn't part of a record.
    func localURL(of path: String, in game: String) -> URL?
    /// True while the game is open in the emulator: its record may be sent, never replaced.
    func isInUse(_ game: String) -> Bool
}

/// The cloud's description of a game's record.
struct RecordManifest: Codable, Equatable {
    /// Goes up by one with every new record sent.
    var version: Int
    /// The device that sent it, as named in its Save Sync settings.
    var device: String
    /// When the newest file in the record was saved.
    var savedAt: Date
    /// Every file in the record, path → SHA-256.
    var files: [String: String]

    static let fileName = "manifest.json"

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys, .prettyPrinted]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) -> RecordManifest? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RecordManifest.self, from: data)
    }
}

/// A game whose record changed on this device and in the cloud since they last agreed.
/// Neither copy is touched until the player picks one.
struct RecordConflict: Codable, Equatable, Identifiable {
    var id: String { game }
    let game: String
    let localSavedAt: Date
    let cloudDevice: String
    let cloudSavedAt: Date
    /// The cloud version seen; a newer one replaces this conflict.
    let cloudVersion: Int
}

struct SyncReport {
    /// Games whose record was sent, or brought in from the cloud.
    var uploaded: [String] = []
    var downloaded: [String] = []
    /// Games left alone because they're open.
    var skipped: [String] = []
    /// Games changed in both places, waiting for the player.
    var conflicts: [RecordConflict] = []
    var backups = 0

    var summary: String {
        var parts: [String] = []
        if !uploaded.isEmpty { parts.append("sent \(uploaded.count) game\(uploaded.count == 1 ? "" : "s")") }
        if !downloaded.isEmpty { parts.append("received \(downloaded.count) game\(downloaded.count == 1 ? "" : "s")") }
        if !conflicts.isEmpty { parts.append("\(conflicts.count) waiting for you to choose") }
        if parts.isEmpty {
            return skipped.isEmpty ? "Everything is up to date." : "Up to date (skipped \(skipped.count))."
        }
        return "Synced: " + parts.joined(separator: ", ") + "."
    }
}

/// What this device and the cloud last agreed a game's record was.
struct RecordBaseline: Codable, Equatable {
    var version: Int
    /// The record's files then, path → SHA-256.
    var files: [String: String]
}

/// Everything the engine remembers between runs, for one service.
struct SyncState: Codable {
    var records: [String: RecordBaseline] = [:]
    var conflicts: [String: RecordConflict] = [:]
    /// Hashes of local files, reused while a file's date and size don't change.
    var hashCache: [String: CachedHash] = [:]

    struct CachedHash: Codable { var modified: Date; var size: Int64; var hash: String }

    static func load(from url: URL) -> SyncState {
        guard let data = try? Data(contentsOf: url),
              let state = try? JSONDecoder().decode(SyncState.self, from: data) else { return SyncState() }
        return state
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// Sync of each game's whole record: battery save, resume point and save states
/// travel together, so a resume point or state never lands next to a save it
/// wasn't made with.
///
/// Each device remembers the record version it last agreed with the cloud. If
/// only this device changed since, its record is sent as the next version; if
/// only the cloud's version moved on, that record is brought in (this device's
/// copy goes to the backups folder first). If both changed, the game is
/// marked conflicted and left alone until the player picks a device's copy.
struct SaveSyncEngine {
    enum Choice { case keepLocal, keepCloud }

    let catalog: SyncCatalog
    let backupsFolder: URL
    /// Where this service's records are remembered.
    let stateURL: URL
    let provider: SaveSyncProvider
    /// This device's name, written into the records it sends.
    let deviceName: String
    /// Records from before manifests existed (per-file sync), to start from.
    var legacyStateURL: URL?

    /// The cloud's view of one game.
    private struct CloudRecord {
        /// Files in the game's cloud folder, by path in the record (manifest excluded).
        var files: [String: RemoteSave]
        var manifestFile: RemoteSave?
    }

    func run(now: Date = Date()) async throws -> SyncReport {
        var state = SyncState.load(from: stateURL)
        migrateLegacyState(into: &state)
        var report = SyncReport()
        let cloud = try await cloudRecords()
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let backupFolder = backupsFolder.appendingPathComponent(Self.stampFormatter.string(from: now), isDirectory: true)

        for game in catalog.games().sorted() {
            let remote = cloud[game] ?? CloudRecord(files: [:])
            let localURLs = catalog.localFiles(of: game)
            let local = try hashes(of: localURLs, state: &state)
            let baseline = state.records[game]
            let cloudManifest = try await manifest(of: remote, game: game, in: scratch)
            let cloudHashes = cloudManifest?.files ?? [:]

            if local.isEmpty && cloudHashes.isEmpty { continue }
            if local == cloudHashes {
                // Both hold the same record already.
                state.records[game] = RecordBaseline(version: cloudManifest?.version ?? 0, files: local)
                state.conflicts[game] = nil
                if cloudManifest == nil && !local.isEmpty {
                    try await send(game, local: localURLs, hashes: local, over: remote, cloud: cloudHashes,
                                   version: 1, state: &state)
                    report.uploaded.append(game)
                }
                continue
            }

            let localChanged: Bool, cloudChanged: Bool
            if let baseline, baseline.version == 0 {
                // Agreed before records had versions: compare the save and the
                // slots that synced then. The resume point is new to sync.
                localChanged = Self.legacy(baseline.files) != Self.legacy(local)
                cloudChanged = Self.legacy(baseline.files) != Self.legacy(cloudHashes)
            } else if let baseline {
                localChanged = Self.primary(baseline.files) != Self.primary(local)
                cloudChanged = baseline.version != (cloudManifest?.version ?? 0)
            } else {
                localChanged = !local.isEmpty
                cloudChanged = cloudManifest != nil
            }

            switch (localChanged, cloudChanged) {
            case (false, false):
                guard baseline?.version == 0, let cloudManifest else { continue }
                // Agreed under per-file sync; only the resume point and extras can differ.
                let resume = LibraryCatalog.path(slot: SaveStateStore.autoSlot, extension: "ss")
                if cloudManifest.version == 0 {
                    // First record for this game: this device writes it.
                    try await send(game, local: localURLs, hashes: local, over: remote, cloud: cloudHashes,
                                   version: 1, state: &state)
                    report.uploaded.append(game)
                } else if local[resume] == nil || local[resume] == cloudHashes[resume] {
                    // Another device already wrote it: take it.
                    if catalog.isInUse(game) { report.skipped.append(game); continue }
                    if try await bringIn(game, manifest: cloudManifest, remote: remote, localURLs: localURLs,
                                         backupFolder: backupFolder, scratch: scratch, state: &state) {
                        report.downloaded.append(game)
                        report.backups += 1
                    }
                } else {
                    let conflict = RecordConflict(game: game, localSavedAt: Self.newest(localURLs) ?? now,
                                                  cloudDevice: cloudManifest.device, cloudSavedAt: cloudManifest.savedAt,
                                                  cloudVersion: cloudManifest.version)
                    state.conflicts[game] = conflict
                    report.conflicts.append(conflict)
                }
            case (true, false):
                try await send(game, local: localURLs, hashes: local, over: remote, cloud: cloudHashes,
                               version: (cloudManifest?.version ?? 0) + 1, state: &state)
                state.conflicts[game] = nil
                report.uploaded.append(game)
            case (false, true):
                if catalog.isInUse(game) { report.skipped.append(game); continue }
                guard let cloudManifest else { continue }
                if try await bringIn(game, manifest: cloudManifest, remote: remote, localURLs: localURLs,
                                     backupFolder: backupFolder, scratch: scratch, state: &state) {
                    report.downloaded.append(game)
                    if !localURLs.isEmpty { report.backups += 1 }
                }
                state.conflicts[game] = nil
            case (true, true):
                guard let cloudManifest else { continue }
                let conflict = RecordConflict(game: game, localSavedAt: Self.newest(localURLs) ?? now,
                                              cloudDevice: cloudManifest.device, cloudSavedAt: cloudManifest.savedAt,
                                              cloudVersion: cloudManifest.version)
                state.conflicts[game] = conflict
                report.conflicts.append(conflict)
            }
        }
        // Games no longer on this device aren't waiting for anything.
        let games = Set(catalog.games())
        for game in state.conflicts.keys where !games.contains(game) { state.conflicts[game] = nil }
        try state.save(to: stateURL)
        return report
    }

    /// Settles a conflicted game by keeping one device's whole record. The other
    /// copy is kept in the backups folder.
    func resolve(_ game: String, keeping choice: Choice, now: Date = Date()) async throws {
        var state = SyncState.load(from: stateURL)
        let cloud = try await cloudRecords()
        let remote = cloud[game] ?? CloudRecord(files: [:])
        let scratch = try makeScratch()
        defer { try? FileManager.default.removeItem(at: scratch) }
        let backupFolder = backupsFolder.appendingPathComponent(Self.stampFormatter.string(from: now), isDirectory: true)
        let cloudManifest = try await manifest(of: remote, game: game, in: scratch)
        let localURLs = catalog.localFiles(of: game)

        switch choice {
        case .keepLocal:
            if let cloudManifest {
                for (path, file) in remote.files where cloudManifest.files[path] != nil {
                    try await provider.download(file, to: backupURL(for: "\(game)/\(path)", label: "Cloud", in: backupFolder))
                }
            }
            let local = try hashes(of: localURLs, state: &state)
            try await send(game, local: localURLs, hashes: local, over: remote, cloud: cloudManifest?.files ?? [:],
                           version: (cloudManifest?.version ?? 0) + 1, state: &state)
        case .keepCloud:
            guard let cloudManifest else {
                throw SyncError.server("That game's save is no longer in the cloud. Sync again.")
            }
            guard try await bringIn(game, manifest: cloudManifest, remote: remote, localURLs: localURLs,
                                    backupFolder: backupFolder, scratch: scratch, state: &state) else {
                throw SyncError.server("The cloud copy is still being written by another device. Try again in a moment.")
            }
        }
        state.conflicts[game] = nil
        try state.save(to: stateURL)
    }

    /// Games waiting for the player to pick a copy.
    func conflicts() -> [RecordConflict] {
        SyncState.load(from: stateURL).conflicts.values.sorted { $0.game < $1.game }
    }

    // MARK: Sending and receiving records

    /// Sends the files the cloud doesn't already hold, then the manifest last, so a
    /// half-finished upload is never taken for a complete record.
    private func send(_ game: String, local: [String: URL], hashes: [String: String], over remote: CloudRecord,
                      cloud cloudHashes: [String: String], version: Int, state: inout SyncState) async throws {
        for (path, url) in local.sorted(by: { $0.key < $1.key }) where cloudHashes[path] != hashes[path] || remote.files[path] == nil {
            let modified = Self.modified(url) ?? Date()
            _ = try await provider.upload(url, as: "\(game)/\(path)", modified: modified, replacing: remote.files[path])
        }
        let manifest = RecordManifest(version: version, device: deviceName,
                                      savedAt: Self.newest(local) ?? Date(), files: hashes)
        let file = FileManager.default.temporaryDirectory.appendingPathComponent("manifest-\(UUID().uuidString).json")
        try manifest.encoded().write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        _ = try await provider.upload(file, as: "\(game)/\(RecordManifest.fileName)", modified: Date(),
                                      replacing: remote.manifestFile)
        state.records[game] = RecordBaseline(version: version, files: hashes)
    }

    /// Replaces this device's record with the cloud's. Every file is fetched and
    /// checked against the manifest first; if any doesn't match (another device is
    /// part-way through sending), nothing changes and it returns false.
    private func bringIn(_ game: String, manifest: RecordManifest, remote: CloudRecord, localURLs: [String: URL],
                         backupFolder: URL, scratch: URL, state: inout SyncState) async throws -> Bool {
        let fm = FileManager.default
        var fetched: [String: URL] = [:]
        for (path, hash) in manifest.files {
            // Files a newer PocketPlay might add are left in the cloud.
            guard catalog.localURL(of: path, in: game) != nil else { continue }
            guard let file = remote.files[path] else { return false }
            let url = scratch.appendingPathComponent(UUID().uuidString)
            try await provider.download(file, to: url)
            guard try Self.sha256(of: url) == hash else { return false }
            try fm.setAttributes([.modificationDate: file.modified], ofItemAtPath: url.path)
            fetched[path] = url
        }
        // This device's copy goes to the backups folder, then the record is swapped in whole.
        for (path, url) in localURLs {
            try fm.copyItem(at: url, to: backupURL(for: "\(game)/\(path)", label: "iPhone", in: backupFolder))
        }
        for (path, url) in localURLs where fetched[path] == nil {
            try? fm.removeItem(at: url)
        }
        for (path, url) in fetched {
            guard let destination = catalog.localURL(of: path, in: game) else { continue }
            let modified = Self.modified(url)
            try replaceFile(at: destination, with: url)
            if let modified { try fm.setAttributes([.modificationDate: modified], ofItemAtPath: destination.path) }
        }
        state.records[game] = RecordBaseline(version: manifest.version,
                                             files: manifest.files.filter { fetched[$0.key] != nil })
        return true
    }

    // MARK: Reading the cloud

    private func cloudRecords() async throws -> [String: CloudRecord] {
        var records: [String: CloudRecord] = [:]
        for file in try await provider.listSaves() {
            let parts = file.name.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            var record = records[parts[0]] ?? CloudRecord(files: [:])
            if parts[1] == RecordManifest.fileName {
                if record.manifestFile.map({ $0.modified < file.modified }) ?? true { record.manifestFile = file }
            } else if record.files[parts[1]].map({ $0.modified < file.modified }) ?? true {
                // If a service holds duplicates, the newest one counts.
                record.files[parts[1]] = file
            }
            records[parts[0]] = record
        }
        return records
    }

    /// The game's manifest. Folders from before manifests existed are read as a
    /// version-0 record of whatever primary files and companions they hold.
    private func manifest(of remote: CloudRecord, game: String, in scratch: URL) async throws -> RecordManifest? {
        if let file = remote.manifestFile {
            let url = scratch.appendingPathComponent(UUID().uuidString)
            try await provider.download(file, to: url)
            if let manifest = RecordManifest.decode(try Data(contentsOf: url)) { return manifest }
        }
        let paths = remote.files.keys.filter { catalog.localURL(of: $0, in: game) != nil }
        guard !paths.isEmpty else { return nil }
        var files: [String: String] = [:]
        for path in paths {
            let url = scratch.appendingPathComponent(UUID().uuidString)
            try await provider.download(remote.files[path]!, to: url)
            files[path] = try Self.sha256(of: url)
        }
        let newest = paths.compactMap { remote.files[$0]?.modified }.max() ?? .distantPast
        return RecordManifest(version: 0, device: "an earlier version of PocketPlay", savedAt: newest, files: files)
    }

    // MARK: Moving from per-file sync

    /// Per-file sync remembered each file's hash; a game whose files all still
    /// match what was last agreed starts out agreed at version 0, so it isn't
    /// taken for a conflict.
    private func migrateLegacyState(into state: inout SyncState) {
        guard state.records.isEmpty, let legacyStateURL,
              let data = try? Data(contentsOf: legacyStateURL),
              let legacy = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let baselines = legacy["baselines"] as? [String: [String: Any]] else { return }
        var games: [String: [String: String]] = [:]
        for (key, value) in baselines {
            guard let hash = value["hash"] as? String else { continue }
            let parts = key.split(separator: "/", maxSplits: 1).map(String.init)
            guard parts.count == 2 else { continue }
            games[parts[0], default: [:]][parts[1]] = hash
        }
        for (game, files) in games { state.records[game] = RecordBaseline(version: 0, files: files) }
    }

    // MARK: Backups: "Sync Backups/<time>/<Game>/[States/]iPhone - <file>"

    private func backupURL(for key: String, label: String, in folder: URL) -> URL {
        let directory = (key as NSString).deletingLastPathComponent
        let target = directory.isEmpty ? folder : folder.appendingPathComponent(directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return Self.unusedURL(in: target, named: label + " - " + (key as NSString).lastPathComponent)
    }

    // MARK: Helpers

    /// The files that decide whether a record changed: the save and the states
    /// themselves. Thumbnails and notes follow them.
    static func primary(_ files: [String: String]) -> [String: String] {
        files.filter { ["sav", "ss"].contains(($0.key as NSString).pathExtension) }
    }

    /// What per-file sync covered: the save and slots 1–8.
    static func legacy(_ files: [String: String]) -> [String: String] {
        primary(files).filter { !$0.key.hasPrefix("States/resume.") }
    }

    private func hashes(of files: [String: URL], state: inout SyncState) throws -> [String: String] {
        var result: [String: String] = [:]
        for (path, url) in files {
            let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
            let modified = values.contentModificationDate ?? .distantPast, size = Int64(values.fileSize ?? 0)
            if let cached = state.hashCache[url.path], cached.modified == modified, cached.size == size {
                result[path] = cached.hash
            } else {
                let hash = try Self.sha256(of: url)
                state.hashCache[url.path] = .init(modified: modified, size: size, hash: hash)
                result[path] = hash
            }
        }
        return result
    }

    private func makeScratch() throws -> URL {
        let url = FileManager.default.temporaryDirectory.appendingPathComponent("PocketPlay Sync \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    static func newest(_ files: [String: URL]) -> Date? { files.values.compactMap(modified).max() }

    static func modified(_ url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// `folder/name`, or `folder/name 2.sav` and so on if that's taken.
    static func unusedURL(in folder: URL, named name: String) -> URL {
        let fm = FileManager.default
        var url = folder.appendingPathComponent(name)
        let stem = (name as NSString).deletingPathExtension, ext = (name as NSString).pathExtension
        var number = 2
        while fm.fileExists(atPath: url.path) {
            url = folder.appendingPathComponent("\(stem) \(number)" + (ext.isEmpty ? "" : "." + ext))
            number += 1
        }
        return url
    }

    static func sha256(of url: URL) throws -> String {
        SHA256.hash(data: try Data(contentsOf: url)).map { String(format: "%02x", $0) }.joined()
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()
}

/// Replaces `destination` with a copy of `source`, creating folders as needed.
/// The copy goes to a temporary file beside it first and is then renamed over
/// the old file in one step, so a crash leaves either the old file or the new
/// one, never neither.
func replaceFile(at destination: URL, with source: URL) throws {
    let fm = FileManager.default
    let folder = destination.deletingLastPathComponent()
    try fm.createDirectory(at: folder, withIntermediateDirectories: true)
    let temp = folder.appendingPathComponent(".\(destination.lastPathComponent).\(UUID().uuidString).sync")
    try fm.copyItem(at: source, to: temp)
    if rename(temp.path, destination.path) != 0 {
        let code = errno
        try? fm.removeItem(at: temp)
        throw CocoaError(.fileWriteUnknown, userInfo: [NSFilePathErrorKey: destination.path,
                                                       NSUnderlyingErrorKey: POSIXError(POSIXErrorCode(rawValue: code) ?? .EIO)])
    }
}
