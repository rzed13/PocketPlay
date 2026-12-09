// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A game on this device, as sync sees it.
struct SyncGame: Equatable {
    /// SHA-1 of the game file: the game's identity everywhere.
    let sha1: String
    let title: String
    let platform: GamePlatform
    /// The game file's name as the player knows it.
    let fileName: String
    let romURL: URL
    let saveURL: URL
    let statesFolder: URL

    var metadata: [String: String] { ["title": title, "platform": platform.rawValue, "fileName": fileName] }
}

/// The library, as sync uses it.
protocol SyncLibrary: AnyObject {
    func games() async -> [SyncGame]
    /// Whether the game is being played: its save and states aren't replaced then.
    func isOpen(_ sha1: String) -> Bool
    /// Adds a game fetched from the cloud. `file` is checked already and may be moved.
    func addGame(sha1: String, from file: URL, metadata: [String: String]) async throws
    /// Applies a title changed on another device.
    func updateGame(sha1: String, metadata: [String: String]) async
    /// Removes a game deleted on another device. Its save and states go to Sync Backups.
    func removeGame(sha1: String) async
}

/// What's being sent or fetched now, for Save Sync's status line.
struct GameTransferProgress: Equatable {
    enum Direction { case sending, receiving }
    var direction: Direction
    var title: String
    var bytes: Int64
    var total: Int64
}

struct SyncReport {
    var sent: Set<String> = []
    var received: Set<String> = []
    var deletedHere: Set<String> = []
    var conflicts: [SyncConflict] = []
    /// Games whose newer cloud copy waits until the game is closed.
    var waitingForClose: Set<String> = []
    /// Game files waiting for Wi-Fi.
    var waitingForWiFi: Set<String> = []
    var noSpace: Set<String> = []
    /// Sent by another device but not all here yet; fetched by a later sync.
    var arriving: Set<String> = []
    /// Title and reason.
    var failed: [(String, String)] = []

    var summary: String? {
        var parts: [String] = []
        if !sent.isEmpty { parts.append("Sent " + Self.list(sent)) }
        if !received.isEmpty { parts.append("Got " + Self.list(received)) }
        if !deletedHere.isEmpty { parts.append("Deleted on another device: " + Self.list(deletedHere)) }
        if !conflicts.isEmpty { parts.append("\(conflicts.count) to choose") }
        if !waitingForClose.isEmpty { parts.append("Close \(Self.list(waitingForClose)) to get its newer save") }
        if !waitingForWiFi.isEmpty { parts.append("Waiting for Wi-Fi: " + Self.list(waitingForWiFi)) }
        if !arriving.isEmpty { parts.append("Still arriving from another device: " + Self.list(arriving)) }
        if !noSpace.isEmpty { parts.append("Not enough free space for \(Self.list(noSpace)) (keeps 1 GB free)") }
        for (title, reason) in failed { parts.append("\(title): \(reason)") }
        return parts.isEmpty ? "Everything is up to date." : parts.joined(separator: ". ") + "."
    }

    private static func list(_ titles: Set<String>) -> String { titles.sorted().joined(separator: ", ") }
}

/// Keeps this device's games, saves and states in step with one cloud folder.
///
/// For each record it compares three things: what's here now, what's in the
/// cloud now, and the version both last agreed on.
///
/// - Changed only here: sent, as the next version.
/// - Changed only in the cloud, or missing here: fetched. A missing file is
///   never taken as a deletion; only deleting in the app deletes.
/// - Changed in both, and different: a conflict, left for the player.
/// - Never agreed (a new device, or a new store): the cloud's copy is fetched,
///   or it's a conflict. Nothing is ever sent over a record this device hasn't
///   seen. A blank battery save counts as no save.
///
/// Sending writes the files first, then the record last, after checking that
/// no other device sent one meanwhile. The previous record goes to History.
struct SyncEngine {
    let cloud: SyncCloud
    let library: SyncLibrary
    /// What this device agreed with this service and account.
    let storeURL: URL
    /// Where this device's copy goes before anything replaces or removes it.
    let backupsFolder: URL
    /// Records deleted here, waiting to be deleted in the cloud.
    let deletions: PendingDeletions
    let deviceName: String
    /// This device's own ID (stays the same when its name changes).
    var deviceID = "unknown"
    /// Told how far a sync has got: records done and records to look at.
    var recordProgress: (_ done: Int, _ total: Int) -> Void = { _, _ in }
    /// Whether games themselves sync (Settings › Save Sync › Sync Games).
    /// Sends this device's game files (ROMs) to the cloud. Game records (a game's
    /// title, its deletion) sync either way, for games on this device.
    var uploadROMs = false
    /// Brings games that aren't here down from the cloud (Download All, Download).
    /// Otherwise a sync handles only the games on this device.
    var downloadROMs = false
    /// False on mobile data unless the player allows it: game files then wait for Wi-Fi.
    var gameTransfersAllowed = true
    var freeSpace: () -> Int64? = SyncEngine.deviceFreeSpace
    /// A game download that would leave less than this free waits.
    var minimumFreeSpace: Int64 = 1 << 30
    /// How many earlier versions of each record the cloud keeps.
    var historyLength = 5
    var progress: (GameTransferProgress?) -> Void = { _ in }

    enum Choice { case keepLocal, keepCloud }

    /// Syncs everything, or only the records of the games in `only`. A quick run
    /// lists only the cloud's records and looks other files up as needed; a full
    /// one walks everything, to clear out what expired (once a day is plenty).
    func run(only: Set<String>? = nil, full: Bool = false, now: Date = Date()) async throws -> SyncReport {
        let run = try await Run(engine: self, now: now, listing: full ? .everything : .records, withMarker: only == nil)
        defer { run.finish() }
        try await run.syncAll(only: only, full: full)
        return run.report
    }

    /// Whether a sync has anything to do: false only when no device has changed
    /// the cloud since this one last synced (one small file read) and nothing
    /// changed here (file dates and sizes, hashing only files that changed).
    /// Anything unclear (the marker unreadable, never synced) means yes.
    func needsSync(now: Date = Date()) async -> Bool {
        do {
            let run = try await Run(engine: self, now: now, listing: .none)
            defer { run.finish() }
            return try await run.needsSync()
        } catch {
            return true
        }
    }

    /// True once a sync has fetched everything the cloud had when sync was set up here.
    func isSetUp() -> Bool { SyncStore.load(from: storeURL).setUp }

    /// Before a game starts: fetches its save and states where the cloud has
    /// newer ones. Lists only the records, reads only records that changed, hashes
    /// nothing unless the cloud moved on, and sends nothing (the next full sync
    /// does). Deletes wait for the full sync too.
    func fetchNewer(game sha1: String, now: Date = Date()) async throws -> SyncReport {
        let run = try await Run(engine: self, now: now, listing: .records)
        defer { run.finish() }
        try await run.fetchNewer(game: sha1)
        return run.report
    }

    /// Settles a game's conflicts by keeping one copy of everything (save and states together).
    func resolve(game sha1: String, keeping choice: Choice, now: Date = Date()) async throws -> SyncReport {
        let run = try await Run(engine: self, now: now, listing: .records)
        defer { run.finish() }
        try await run.resolve(game: sha1, keeping: choice)
        try await run.settleMarker()
        return run.report
    }

    func conflicts() -> [SyncConflict] {
        SyncStore.load(from: storeURL).conflicts.values.sorted { $0.key < $1.key }
    }

    /// Games in the cloud, live and deleted, read fresh.
    func cloudGames() async throws -> [RemoteRecord] {
        let run = try await Run(engine: self, now: Date(), listing: .records)
        defer { run.finish() }
        return try await run.allRecords(of: .game)
    }

    /// Saves and states deleted in the last 30 days whose files the cloud still has.
    func deletedSavesAndStates(now: Date = Date()) async throws -> [RemoteRecord] {
        let run = try await Run(engine: self, now: now, listing: .records)
        defer { run.finish() }
        // A deleted game's save and states come back with the game, so aren't listed apart.
        let deletedGames = Set(try await run.allRecords(of: .game).filter { $0.deletedAt != nil }.map(\.key.gameID))
        return try await (run.allRecords(of: .save) + run.allRecords(of: .state)).filter {
            guard let when = $0.deletedAt, !deletedGames.contains($0.key.gameID) else { return false }
            return now.timeIntervalSince(when) < PendingDeletions.lifetime && !$0.files.isEmpty
        }
    }

    /// Brings back a deleted game and its save and states (or only some kinds),
    /// if the cloud still has them.
    func restore(game sha1: String, kinds: Set<RecordKind> = Set(RecordKind.allCases), now: Date = Date()) async throws {
        let run = try await Run(engine: self, now: now)
        defer { run.finish() }
        try await run.restore(game: sha1, kinds: kinds)
        try await run.settleMarker()
    }

    static func deviceFreeSpace() -> Int64? {
        let home = URL(fileURLWithPath: NSHomeDirectory())
        let values = try? home.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return values?.volumeAvailableCapacityForImportantUsage
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()
}

/// A record as it is on this device.
private struct LocalRecord {
    var files: [String: URL]
    var metadata: [String: String]
    var game: SyncGame
}

/// One sync, from listing the cloud to saving what was agreed.
private final class Run {
    let engine: SyncEngine
    let now: Date
    var store: SyncStore
    var report = SyncReport()
    let scratch: URL
    /// The cloud's files by path, kept current as this sync writes.
    var listing: [String: RemoteSave] = [:]
    var games: [String: SyncGame] = [:]
    lazy var backupFolder = engine.backupsFolder
        .appendingPathComponent(SyncEngine.stampFormatter.string(from: now), isDirectory: true)

    enum Listing { case everything, records, none }
    /// Only Records/ (or nothing) was listed: other files are looked up one by one.
    let partial: Bool
    /// The cloud's change marker when this sync began.
    var marker: ChangeMarker?
    var markerWritten = false

    /// `withMarker`: read the change marker first (before listing, so nothing
    /// that lands after it is taken as seen). Only a sync of everything needs it.
    init(engine: SyncEngine, now: Date, listing mode: Listing = .everything, withMarker: Bool = false) async throws {
        self.engine = engine
        self.now = now
        store = SyncStore.load(from: engine.storeURL)
        scratch = FileManager.default.temporaryDirectory
            .appendingPathComponent("PocketPlay Sync \(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: scratch, withIntermediateDirectories: true)
        partial = mode != .everything
        if withMarker { marker = try? await readMarker() }
        switch mode {
        case .everything: for file in try await engine.cloud.listAll() { listing[file.name] = file }
        case .records: for file in try await engine.cloud.list("Records") { listing[file.name] = file }
        case .none: return
        }
    }

    // MARK: Who changed the cloud last

    func readMarker() async throws -> ChangeMarker? {
        guard let file = try await engine.cloud.remoteFile(at: ChangeMarker.path) else { return nil }
        listing[ChangeMarker.path] = file
        let url = scratch.appendingPathComponent(UUID().uuidString)
        try await engine.cloud.get(file, to: url) { _ in }
        return try ChangeMarker.decode(Data(contentsOf: url))
    }

    /// Written after everything else a sync sent, so a device that sees it
    /// changed finds the records it's about already there.
    func writeMarker() async throws {
        // Another device wrote since this sync began: what it changed may not
        // have been seen here, so the next check looks properly.
        let changedMeanwhile = (try? await readMarker())?.id != self.marker?.id
        let marker = ChangeMarker(id: UUID().uuidString, deviceID: engine.deviceID, device: engine.deviceName, time: now)
        let url = scratch.appendingPathComponent(UUID().uuidString)
        try marker.encoded().write(to: url)
        listing[ChangeMarker.path] = try await engine.cloud.put(url, as: ChangeMarker.path,
                                                                replacing: try await lookUp(ChangeMarker.path)) { _ in }
        store.seenMarker = changedMeanwhile ? nil : marker.id
        markerWritten = true
        store.markerOwed = false
    }

    /// After a resolve or restore: tells other devices if anything was sent.
    func settleMarker() async throws {
        try saveStore()
        guard store.markerOwed else { return }
        try await writeMarker()
        try saveStore()
    }

    /// Devices/<id>.json: which devices sync, by name, and when each last did.
    func registerDevice() async throws {
        let path = "Devices/\(engine.deviceID).json"
        let info = ["id": engine.deviceID, "name": engine.deviceName, "lastSync": ISO8601DateFormatter().string(from: now)]
        let url = scratch.appendingPathComponent(UUID().uuidString)
        try JSONSerialization.data(withJSONObject: info, options: [.sortedKeys]).write(to: url)
        _ = try await engine.cloud.put(url, as: path, replacing: try await lookUp(path)) { _ in }
        store.registeredAs = engine.deviceName
    }

    func needsSync() async throws -> Bool {
        guard store.setUp, let seen = store.seenMarker,
              let marker = try await readMarker(), marker.id == seen else { return true }
        // The cloud is as this device last saw it. Anything new here?
        if !engine.deletions.all.isEmpty { return true }
        await loadGames()
        for kind in [RecordKind.game, .save, .state, .cheats, .extras] {
            let locals = try localRecords(of: kind)
            for (key, local) in locals {
                // A game never sent, on a device that doesn't upload ROMs, has nothing to send.
                if kind == .game, store.agreed[key] == nil, !engine.uploadROMs { continue }
                guard let agreed = store.agreed[key], try digest(of: local, key: key) == agreed.digest else { return true }
            }
            // Agreed but gone here: to be fetched again.
            for key in store.agreed.keys where key.kind == kind && locals[key] == nil {
                guard games[key.gameID] != nil, kind != .game,
                      store.records[key]?.record.deletedAt == nil else { continue }
                return true
            }
        }
        try saveStore()
        return false
    }

    // MARK: Folders named after games

    /// The folder a game's files go in: where its files already are (so a device
    /// that hasn't heard of a rename yet doesn't start a second folder), or one
    /// named after its title.
    func folderName(for gameID: String, title: String) -> String {
        for (key, cached) in store.records where key.gameID == gameID && cached.record.deletedAt == nil {
            for file in cached.record.files.values {
                let parts = file.blob.split(separator: "/")
                if parts.count == 3, RecordKind.cloudFolders.contains(String(parts[0])) { return String(parts[1]) }
            }
        }
        return RecordKey.folderName(title: title, sha1: gameID)
    }

    /// A file a record names; if its folder has been renamed since, found by its
    /// name in the game's folder now.
    func lookUpBlob(_ path: String, gameID: String) async throws -> RemoteSave? {
        if let file = try await lookUp(path) { return file }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 3, RecordKind.cloudFolders.contains(parts[0]) else { return nil }
        let title = games[gameID]?.title ?? store.records[.game(gameID)]?.record.metadata["title"] ?? parts[1]
        let current = folderName(for: gameID, title: title)
        var candidates = [current, RecordKey.folderName(title: title, sha1: gameID)]
        candidates.removeAll { $0 == parts[1] }
        for folder in candidates {
            if let file = try await lookUp("\(parts[0])/\(folder)/\(parts[2])") { return file }
        }
        return nil
    }

    /// Renames a game's cloud folders after its title, then rewrites its records
    /// to say where their files are now. Contents are moved, never copied.
    /// Records that change meanwhile keep their old paths, which still resolve.
    func rehome(_ gameID: String, title: String) async throws {
        let target = RecordKey.folderName(title: title, sha1: gameID)
        var records: [(RemoteRecord, RemoteSave)] = []
        for key in remoteKeys(of: nil) where key.gameID == gameID {
            guard let file = listing[key.recordPath], let record = try await record(at: file, for: key),
                  record.deletedAt == nil else { continue }
            records.append((record, file))
        }
        var moves: Set<[String]> = []
        for (record, _) in records {
            for file in record.files.values {
                let parts = file.blob.split(separator: "/").map(String.init)
                if parts.count == 3, RecordKind.cloudFolders.contains(parts[0]), parts[1] != target { moves.insert([parts[0], parts[1]]) }
            }
        }
        guard !moves.isEmpty else { return }
        for move in moves.sorted(by: { $0.joined() < $1.joined() }) {
            try await engine.cloud.move("\(move[0])/\(move[1])", to: "\(move[0])/\(target)")
        }
        // Moved files are looked up afresh.
        listing = listing.filter { path, _ in !moves.contains { path.hasPrefix("\($0[0])/\($0[1])/") } }
        for (record, file) in records {
            var moved = record
            for (name, entry) in record.files {
                let parts = entry.blob.split(separator: "/").map(String.init)
                guard parts.count == 3, moves.contains([parts[0], parts[1]]) else { continue }
                moved.files[name]?.blob = "\(parts[0])/\(target)/\(parts[2])"
            }
            guard moved != record else { continue }
            moved.version += 1
            moved.device = engine.deviceName
            if try await write(moved, over: file, previous: record) {
                store.markerOwed = true
                store.seenMarker = nil
            }
        }
    }

    /// A cloud file, from the listing or (after a partial one) looked up.
    func lookUp(_ path: String) async throws -> RemoteSave? {
        if let file = listing[path] { return file }
        guard partial else { return nil }
        let file = try await engine.cloud.remoteFile(at: path)
        listing[path] = file
        return file
    }

    func finish() {
        try? FileManager.default.removeItem(at: scratch)
        engine.progress(nil)
    }

    func saveStore() throws {
        // Sent something and the marker isn't rewritten yet: the next check looks properly.
        if !report.sent.isEmpty && !markerWritten {
            store.markerOwed = true
            store.seenMarker = nil
        }
        store.hashes = store.hashes.filter { FileManager.default.fileExists(atPath: $0.key) }
        try store.save(to: engine.storeURL)
    }

    // MARK: Syncing

    func syncAll(only: Set<String>?, full: Bool) async throws {
        engine.deletions.prune(now: now)
        let pending = engine.deletions.all
        let kinds: [RecordKind] = [.game, .save, .state, .cheats, .extras]
        await loadGames()
        // Renamed here since the last sync: its cloud folders take the new name.
        for game in games.values.sorted(by: { $0.sha1 < $1.sha1 }) where only?.contains(game.sha1) ?? true {
            guard let last = store.titles[game.sha1] else {
                store.titles[game.sha1] = game.title
                continue
            }
            if last != game.title, (try? await rehome(game.sha1, title: game.title)) != nil {
                store.titles[game.sha1] = game.title
            }
        }
        // Only games here count (and those being downloaded).
        let total = remoteKeys(of: nil).filter {
            (only?.contains($0.gameID) ?? true) && (games[$0.gameID] != nil || engine.downloadROMs)
        }.count
        var done = 0
        engine.recordProgress(0, total)
        for kind in kinds {
            await loadGames()
            let locals = try localRecords(of: kind)
            var keys = Set(locals.keys)
            keys.formUnion(remoteKeys(of: kind))
            keys.formUnion(pending.keys.filter { $0.kind == kind })
            keys.formUnion(store.agreed.keys.filter { $0.kind == kind })
            for key in keys.sorted() {
                if let only, !only.contains(key.gameID) { continue }
                if listing[key.recordPath] != nil {
                    done += 1
                    engine.recordProgress(min(done, total), total)
                }
                // Everything syncs only where its game is (or where it was just deleted,
                // to delete it everywhere). A game not here comes only when downloaded.
                if games[key.gameID] == nil && pending[key] == nil && !(kind == .game && engine.downloadROMs) { continue }
                do {
                    try await sync(key, local: locals[key], deletedAt: pending[key])
                } catch SyncError.notYetHere {
                    report.arriving.insert(title(of: key))
                } catch {
                    report.failed.append((title(of: key), error.localizedDescription))
                }
                try saveStore()
            }
        }
        if only == nil && full { try await purgeExpired() }
        if !report.sent.isEmpty || store.registeredAs != engine.deviceName { try await registerDevice() }
        try saveStore()
        if store.markerOwed || (only == nil && marker == nil) {
            try await writeMarker()
        } else if only == nil {
            // Up to date with the cloud as it was when this began.
            store.seenMarker = marker?.id
        }
        // Set up once everything listed was dealt with: nothing failed, waited or was refused.
        if only == nil, report.failed.isEmpty, report.waitingForClose.isEmpty, report.noSpace.isEmpty, report.arriving.isEmpty {
            store.setUp = true
        }
        try saveStore()
    }

    func fetchNewer(game sha1: String) async throws {
        guard let game = await engine.library.games().first(where: { $0.sha1 == sha1 }) else { return }
        games = [sha1: game]
        let pending = engine.deletions.all
        var keys: [RecordKey] = []
        for kind in [RecordKind.save, .state, .cheats, .extras] {
            keys += remoteKeys(of: kind).filter { $0.gameID == sha1 && pending[$0] == nil }
        }
        guard !keys.isEmpty else { return }
        let locals = try localRecords(of: .save).merging(try localRecords(of: .state)) { a, _ in a }
            .merging(try localRecords(of: .cheats)) { a, _ in a }
            .merging(try localRecords(of: .extras)) { a, _ in a }
        for key in keys.sorted() {
            do {
                // Read again only if its file changed since last time.
                guard let remote = try await record(at: listing[key.recordPath], for: key),
                      remote.deletedAt == nil else { continue }
                let local = locals[key]
                // Nothing new in the cloud, and it's here: no need to look closer.
                if local != nil, let agreed = store.agreed[key],
                   agreed.version == remote.version, agreed.digest == remote.digest { continue }
                // The cloud moved on (or it's missing here): the usual rules,
                // which can't send anything when the cloud is ahead.
                try await sync(key, local: local, deletedAt: nil)
            } catch SyncError.notYetHere {
                report.arriving.insert(title(of: key))
            } catch {
                report.failed.append((title(of: key), error.localizedDescription))
            }
        }
        try saveStore()
    }

    func sync(_ key: RecordKey, local: LocalRecord?, deletedAt: Date?) async throws {
        let remote = try await record(at: listing[key.recordPath], for: key)
        // Read again: a file iCloud only now brought onto this device has its real revision.
        let remoteFile = listing[key.recordPath]
        if remoteFile != nil && remote == nil { throw SyncError.server("its cloud record couldn't be read") }
        let agreed = store.agreed[key]
        let localDigest = try local.map { try digest(of: $0, key: key) }
        var deletedAt = deletedAt

        // Saved again after it was deleted: the delete no longer applies.
        if let when = deletedAt, let local, (local.files.values.compactMap(modificationDate).max() ?? .distantPast) > when {
            engine.deletions.remove([key])
            deletedAt = nil
        }

        // Deleted here.
        if let deletedAt {
            guard let remote, remote.deletedAt == nil else {
                engine.deletions.remove([key])
                if let remote { store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest) }
                return
            }
            if agreed?.version == remote.version {
                var gone = remote
                gone.version += 1
                gone.device = engine.deviceName
                gone.deletedAt = deletedAt
                if try await write(gone, over: remoteFile, previous: remote) {
                    report.sent.insert(title(of: key))
                    engine.deletions.remove([key])
                }
            } else {
                // Changed on another device after this one last saw it: that copy
                // is kept, and comes back here if the game is still here.
                engine.deletions.remove([key])
                if games[key.gameID] != nil || (key.kind == .game && engine.downloadROMs) { try await fetch(remote, over: local) }
            }
            return
        }

        // Deleted in the cloud.
        if let remote, remote.deletedAt != nil {
            if agreed?.version == remote.version { return }
            guard let local, let localDigest else {
                store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest)
                return
            }
            if localDigest == agreed?.digest || localDigest == remote.digest {
                try await removeHere(key, local: local)
                store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest)
                report.deletedHere.insert(title(of: key))
            } else {
                // Changed here since: kept, and sent as the newest version.
                if try await send(key, local: local, version: remote.version + 1, over: remoteFile, previous: remote) {
                    report.sent.insert(title(of: key))
                }
            }
            return
        }

        guard let remote else {
            guard let local else {
                store.agreed[key] = nil
                return
            }
            if try await send(key, local: local, version: (agreed?.version ?? 0) + 1, over: nil, previous: nil) {
                report.sent.insert(title(of: key))
            }
            return
        }

        // In the cloud. Missing here: fetched, whatever was agreed before.
        guard let local, let localDigest else {
            try await fetch(remote, over: nil)
            return
        }
        if localDigest == remote.digest {
            if key.kind == .game, remote.metadata != local.metadata {
                // Same game; only the title differs, and the cloud's is newer.
                await adoptTitle(of: remote)
            }
            store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest)
            store.conflicts[key] = nil
            return
        }
        guard let agreed else {
            // Never agreed: this device's copy is never sent over the cloud's.
            conflict(key, local: local, remote: remote)
            return
        }
        let localChanged = localDigest != agreed.digest
        // Only content counts: a record rewritten for a renamed folder has a new
        // version and the same contents.
        let remoteChanged = remote.digest != agreed.digest
        switch (localChanged, remoteChanged) {
        case (true, false):
            if try await send(key, local: local, version: remote.version + 1, over: remoteFile, previous: remote) {
                report.sent.insert(title(of: key))
                store.conflicts[key] = nil
            }
        case (false, true):
            try await fetch(remote, over: local)
        case (true, true):
            conflict(key, local: local, remote: remote)
        case (false, false):
            break
        }
    }

    func conflict(_ key: RecordKey, local: LocalRecord, remote: RemoteRecord) {
        let conflict = SyncConflict(key: key, localSavedAt: local.files.values.compactMap(modificationDate).max() ?? now,
                                    cloudDevice: remote.device, cloudSavedAt: remote.savedAt, cloudVersion: remote.version)
        store.conflicts[key] = conflict
        report.conflicts.append(conflict)
    }

    // MARK: Conflicts and restoring

    func resolve(game sha1: String, keeping choice: SyncEngine.Choice) async throws {
        await loadGames()
        let keys = store.conflicts.keys.filter { $0.gameID == sha1 }.sorted()
        for kind in RecordKind.allCases {
            let locals = try localRecords(of: kind)
            for key in keys where key.kind == kind {
                let fresh = try await engine.cloud.remoteFile(at: key.recordPath)
                listing[key.recordPath] = fresh
                guard let remote = try await record(at: fresh, for: key) else {
                    store.conflicts[key] = nil
                    continue
                }
                let remoteFile = listing[key.recordPath]
                switch choice {
                case .keepLocal:
                    if let local = locals[key] {
                        guard try await send(key, local: local, version: remote.version + 1, over: remoteFile,
                                             previous: remote) else {
                            try saveStore()
                            throw SyncError.server("Another device sent this game's saves just now. Sync again, then choose.")
                        }
                    }
                case .keepCloud:
                    if engine.library.isOpen(sha1) {
                        throw SyncError.server("Close the game first.")
                    }
                    // The other device's files may still be arriving: give them a little longer.
                    var tries = 0
                    while true {
                        do {
                            try await fetch(remote, over: locals[key])
                            break
                        } catch SyncError.notYetHere where tries < 3 {
                            tries += 1
                            try await Task.sleep(nanoseconds: 2_000_000_000)
                        }
                    }
                }
                store.conflicts[key] = nil
                try saveStore()
            }
        }
        try saveStore()
    }

    func allRecords(of kind: RecordKind) async throws -> [RemoteRecord] {
        var records: [RemoteRecord] = []
        for (path, file) in listing where path.hasPrefix("Records/\(kind.rawValue)-") && path.hasSuffix(".json") {
            let name = String(path.dropFirst("Records/".count).dropLast(".json".count))
            guard let key = RecordKey(name), let record = try await record(at: file, for: key) else { continue }
            records.append(record)
        }
        try saveStore()
        return records.sorted { ($0.metadata["title"] ?? "") < ($1.metadata["title"] ?? "") }
    }

    func restore(game sha1: String, kinds: Set<RecordKind>) async throws {
        for (path, file) in listing.sorted(by: { $0.key < $1.key }) where path.hasPrefix("Records/") && path.hasSuffix(".json") {
            let name = String(path.dropFirst("Records/".count).dropLast(".json".count))
            guard let key = RecordKey(name), key.gameID == sha1, kinds.contains(key.kind),
                  let record = try await record(at: file, for: key), record.deletedAt != nil, !record.files.isEmpty else { continue }
            guard record.files.values.allSatisfy({ listing[$0.blob] != nil }) else { continue }
            let file = listing[path]
            var back = record
            back.version += 1
            back.device = engine.deviceName
            back.deletedAt = nil
            if try await write(back, over: file, previous: record) {
                // Other devices' quick check must see it.
                store.markerOwed = true
                store.seenMarker = nil
            }
            engine.deletions.remove([key])
        }
        try saveStore()
    }

    // MARK: Local records

    func loadGames() async {
        games = Dictionary(await engine.library.games().map { ($0.sha1, $0) }, uniquingKeysWith: { a, _ in a })
    }

    func localRecords(of kind: RecordKind) throws -> [RecordKey: LocalRecord] {
        let fm = FileManager.default
        var records: [RecordKey: LocalRecord] = [:]
        for game in games.values {
            switch kind {
            case .game:
                records[.game(game.sha1)] = LocalRecord(files: ["rom": game.romURL], metadata: game.metadata, game: game)
            case .save:
                // A blank save holds no progress: as good as none.
                if fm.fileExists(atPath: game.saveURL.path), !FileHash.isBlank(game.saveURL) {
                    records[.save(game.sha1)] = LocalRecord(files: ["sav": game.saveURL], metadata: [:], game: game)
                }
            case .state:
                for slot in SaveStateStore.slotIDs(in: game.statesFolder) {
                    let state = Self.stateURL(game, slot: slot, ext: "ss")
                    guard fm.fileExists(atPath: state.path) else { continue }
                    var files: [String: URL] = [:]
                    for ext in Self.stateExtensions {
                        let url = Self.stateURL(game, slot: slot, ext: ext)
                        if fm.fileExists(atPath: url.path) { files[ext] = url }
                    }
                    records[.state(game.sha1, slot: slot)] = LocalRecord(files: files, metadata: [:], game: game)
                }
            case .cheats:
                let url = Self.cheatsURL(game)
                if fm.fileExists(atPath: url.path) {
                    records[.cheats(game.sha1)] = LocalRecord(files: ["json": url], metadata: [:], game: game)
                }
            case .extras:
                let url = GameExtras.url(in: game.statesFolder)
                guard fm.fileExists(atPath: url.path) else { continue }
                var files = ["json": url]
                let patches = GameExtras.patchesURL(in: game.statesFolder)
                for name in (try? fm.contentsOfDirectory(atPath: patches.path)) ?? [] where Self.isPatchFile(name) {
                    files["patch-" + name] = patches.appendingPathComponent(name)
                }
                records[.extras(game.sha1)] = LocalRecord(files: files, metadata: [:], game: game)
            }
        }
        return records
    }

    static let stateExtensions = ["ss", "png", "json"]

    /// A file of a game's Patches folder: "<uuid>.<ips|bps|ups|sav>", nothing else.
    static func isPatchFile(_ name: String) -> Bool {
        let parts = name.split(separator: ".")
        return parts.count == 2 && UUID(uuidString: String(parts[0])) != nil
            && ["ips", "bps", "ups", "sav"].contains(parts[1].lowercased())
    }

    /// A game's cheats, kept beside its states.
    static func cheatsURL(_ game: SyncGame) -> URL {
        game.statesFolder.appendingPathComponent(CheatStore.fileName)
    }

    static func stateURL(_ game: SyncGame, slot: Int, ext: String) -> URL {
        game.statesFolder.appendingPathComponent("slot-\(slot).\(ext)")
    }

    /// Where a record's file lives on this device.
    func localURL(_ key: RecordKey, file: String) -> URL? {
        guard let game = games[key.gameID] else { return nil }
        switch key.kind {
        case .game: return file == "rom" ? game.romURL : nil
        case .save: return file == "sav" ? game.saveURL : nil
        case .state:
            guard let slot = key.slot, slot >= 0, Self.stateExtensions.contains(file) else { return nil }
            return Self.stateURL(game, slot: slot, ext: file)
        case .cheats:
            return file == "json" ? Self.cheatsURL(game) : nil
        case .extras:
            if file == "json" { return GameExtras.url(in: game.statesFolder) }
            let name = String(file.dropFirst("patch-".count))
            guard file.hasPrefix("patch-"), Self.isPatchFile(name) else { return nil }
            return GameExtras.patchesURL(in: game.statesFolder).appendingPathComponent(name)
        }
    }

    func remoteKeys(of kind: RecordKind?) -> [RecordKey] {
        listing.keys.compactMap { path in
            guard path.hasPrefix("Records/"), path.hasSuffix(".json") else { return nil }
            return RecordKey(String(path.dropFirst("Records/".count).dropLast(".json".count)))
        }.filter { kind == nil || $0.kind == kind }
    }

    func hash(of url: URL, key: RecordKey, file: String) throws -> String {
        // A game file's hash is its SHA-1, which is the game's identity already.
        if key.kind == .game && file == "rom" { return key.identifier }
        let values = try url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let modified = values.contentModificationDate ?? .distantPast, size = Int64(values.fileSize ?? 0)
        if let cached = store.hashes[url.path], cached.modified == modified, cached.size == size { return cached.hash }
        let hash = try FileHash.sha256(of: url)
        store.hashes[url.path] = .init(modified: modified, size: size, hash: hash)
        return hash
    }

    func digest(of local: LocalRecord, key: RecordKey) throws -> String {
        var hashes: [String: String] = [:]
        for (file, url) in local.files { hashes[file] = try hash(of: url, key: key, file: file) }
        return RemoteRecord.digest(files: hashes, metadata: local.metadata)
    }

    func title(of key: RecordKey) -> String {
        games[key.gameID]?.title ?? store.records[.game(key.gameID)]?.record.metadata["title"] ?? "a game"
    }

    // MARK: Reading records

    /// The record in a cloud file, read again only if the file changed.
    func record(at file: RemoteSave?, for key: RecordKey) async throws -> RemoteRecord? {
        guard var file else { return nil }
        if file.revision != RemoteSave.pendingRevision, let cached = store.records[key], cached.revision == file.revision {
            return cached.record
        }
        let url = scratch.appendingPathComponent(UUID().uuidString)
        try await engine.cloud.get(file, to: url) { _ in }
        if file.revision == RemoteSave.pendingRevision, let now = try await engine.cloud.remoteFile(at: file.name) {
            file = now
            listing[file.name] = now
        }
        guard let record = RemoteRecord.decode(try Data(contentsOf: url)), record.key == key else { return nil }
        store.records[key] = .init(revision: file.revision, record: record)
        return record
    }

    // MARK: Sending

    /// Sends a record: its files (those not in the cloud already), then the record.
    func send(_ key: RecordKey, local: LocalRecord, version: Int, over remoteFile: RemoteSave?,
              previous: RemoteRecord?) async throws -> Bool {
        let isGame = key.kind == .game
        var files: [String: RecordFile] = [:]
        for (file, url) in local.files.sorted(by: { $0.key < $1.key }) {
            let hash = try hash(of: url, key: key, file: file)
            let size = Int64((try url.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? 0)
            let blob = key.blobPath(file: file, hash: hash, folder: folderName(for: key.gameID, title: local.game.title))
            files[file] = RecordFile(hash: hash, size: size, blob: blob)
            guard try await lookUp(blob) == nil else { continue }
            // Not in the cloud, and this device doesn't upload ROMs: not sent.
            if isGame && !engine.uploadROMs { return false }
            if isGame && !engine.gameTransfersAllowed {
                report.waitingForWiFi.insert(local.game.title)
                return false
            }
            let title = local.game.title
            let progress = engine.progress
            if isGame { progress(GameTransferProgress(direction: .sending, title: title, bytes: 0, total: size)) }
            let stored = try await engine.cloud.put(url, as: blob, replacing: nil) { bytes in
                if isGame { progress(GameTransferProgress(direction: .sending, title: title, bytes: bytes, total: size)) }
            }
            listing[blob] = stored
        }
        let savedAt = local.files.values.compactMap(modificationDate).max() ?? now
        let record = RemoteRecord(key: key, version: version, device: engine.deviceName, savedAt: savedAt,
                                  files: files, metadata: local.metadata, deletedAt: nil)
        return try await write(record, over: remoteFile, previous: previous)
    }

    /// Writes a record over the one this sync read, unless another device has
    /// written it since. The one replaced goes to History.
    func write(_ record: RemoteRecord, over remoteFile: RemoteSave?, previous: RemoteRecord?) async throws -> Bool {
        let key = record.key
        let record = record.normalized
        let url = scratch.appendingPathComponent("record-\(UUID().uuidString).json")
        try record.encoded().write(to: url)
        // Last look before writing.
        let current = try await engine.cloud.remoteFile(at: key.recordPath)
        guard current?.revision == remoteFile?.revision else { return false }
        if let previous {
            let old = scratch.appendingPathComponent("history-\(UUID().uuidString).json")
            try previous.encoded().write(to: old)
            let path = "\(key.historyFolder)/v\(previous.version).json"
            listing[path] = try await engine.cloud.put(old, as: path, replacing: listing[path]) { _ in }
        }
        let stored = try await engine.cloud.put(url, as: key.recordPath, replacing: current) { _ in }
        listing[key.recordPath] = stored
        store.records[key] = .init(revision: stored.revision, record: record)
        store.agreed[key] = AgreedVersion(version: record.version, digest: record.digest)
        store.conflicts[key] = nil

        // Two devices can still write at the same moment: whichever record is there now counts.
        if let there = try await engine.cloud.remoteFile(at: key.recordPath), there.revision != stored.revision {
            listing[key.recordPath] = there
            if try await self.record(at: there, for: key) != record { store.agreed[key] = nil }
        }
        try await pruneHistory(of: key, keeping: record)
        return true
    }

    /// Keeps the last few versions of a record; files only older versions used are deleted.
    func pruneHistory(of key: RecordKey, keeping current: RemoteRecord) async throws {
        if partial {
            for file in try await engine.cloud.list(key.historyFolder) { listing[file.name] = file }
        }
        let prefix = key.historyFolder + "/v"
        let versions = listing.keys.filter { $0.hasPrefix(prefix) && $0.hasSuffix(".json") }
            .compactMap { path -> (Int, String)? in
                Int(path.dropFirst(prefix.count).dropLast(".json".count)).map { ($0, path) }
            }
            .sorted { $0.0 > $1.0 }
        guard versions.count > engine.historyLength else { return }
        var kept = Set(current.files.values.map(\.blob))
        for (_, path) in versions.prefix(engine.historyLength) {
            if let old = try await historyRecord(at: path) { kept.formUnion(old.files.values.map(\.blob)) }
        }
        for (_, path) in versions.dropFirst(engine.historyLength) {
            if let old = try await historyRecord(at: path) {
                for blob in Set(old.files.values.map(\.blob)).subtracting(kept) {
                    if let file = try await lookUpBlob(blob, gameID: key.gameID) { try await engine.cloud.delete(file) }
                    listing[blob] = nil
                }
            }
            if let file = listing[path] { try await engine.cloud.delete(file) }
            listing[path] = nil
        }
    }

    func historyRecord(at path: String) async throws -> RemoteRecord? {
        guard let file = listing[path] else { return nil }
        let url = scratch.appendingPathComponent(UUID().uuidString)
        try await engine.cloud.get(file, to: url) { _ in }
        return RemoteRecord.decode(try Data(contentsOf: url))
    }

    /// A record deleted more than 30 days ago keeps only its tombstone.
    func purgeExpired() async throws {
        for key in remoteKeys(of: .game) + remoteKeys(of: .save) + remoteKeys(of: .state) {
            guard let cached = store.records[key]?.record, let deletedAt = cached.deletedAt,
                  now.timeIntervalSince(deletedAt) > PendingDeletions.lifetime, !cached.files.isEmpty else { continue }
            guard let record = try await record(at: listing[key.recordPath], for: key), record.deletedAt != nil else { continue }
            let file = listing[key.recordPath]
            var emptied = record
            emptied.files = [:]
            emptied.version += 1
            guard try await write(emptied, over: file, previous: nil) else { continue }
            for blob in Set(record.files.values.map(\.blob)) {
                if let blobFile = listing[blob] { try await engine.cloud.delete(blobFile) }
                listing[blob] = nil
            }
            for (path, old) in listing where path.hasPrefix(key.historyFolder + "/") {
                if let history = try await historyRecord(at: path) {
                    for blob in history.files.values.map(\.blob) {
                        if let blobFile = listing[blob] { try await engine.cloud.delete(blobFile) }
                        listing[blob] = nil
                    }
                }
                try await engine.cloud.delete(old)
                listing[path] = nil
            }
        }
    }

    // MARK: Fetching

    /// Brings a record in. Every file is fetched and checked first; then this
    /// device's copy goes to Sync Backups and the record is swapped in whole.
    func fetch(_ remote: RemoteRecord, over local: LocalRecord?) async throws {
        let key = remote.key
        if key.kind != .game, engine.library.isOpen(key.gameID) {
            report.waitingForClose.insert(title(of: key))
            return
        }
        if key.kind == .game {
            try await fetchGame(remote, here: local != nil)
            return
        }
        var fetched: [String: URL] = [:]
        for (file, entry) in remote.files {
            guard let destination = localURL(key, file: file) else { continue }
            if FileManager.default.fileExists(atPath: destination.path),
               (try? hash(of: destination, key: key, file: file)) == entry.hash { continue }
            // The record can get here before its files (iCloud brings them down
            // separately, Drive can list them late): tried again next sync.
            guard let blob = try await lookUpBlob(entry.blob, gameID: key.gameID) else { throw SyncError.notYetHere }
            let url = scratch.appendingPathComponent(UUID().uuidString)
            try await engine.cloud.get(blob, to: url) { _ in }
            guard try FileHash.sha256(of: url) == entry.hash else {
                throw SyncError.server("a file of its cloud copy didn't match, so nothing was changed")
            }
            fetched[file] = url
        }
        if let local {
            for (file, url) in local.files where fetched[file] != nil || remote.files[file] == nil {
                try backUp(url, key: key)
            }
            for (file, url) in local.files where remote.files[file] == nil {
                try? FileManager.default.removeItem(at: url)
            }
        }
        // A blank save left by a game started before its save arrived is kept too.
        if key.kind == .save, local == nil, let destination = localURL(key, file: "sav"),
           FileManager.default.fileExists(atPath: destination.path), fetched["sav"] != nil {
            try backUp(destination, key: key)
        }
        for (file, url) in fetched {
            guard let destination = localURL(key, file: file) else { continue }
            try replaceFile(at: destination, with: url)
            try? FileManager.default.setAttributes([.modificationDate: remote.savedAt], ofItemAtPath: destination.path)
            // Its hash is known: never left to a cached one from the file it replaced
            // (same size, and a date that can fall in the same second).
            if let entry = remote.files[file], let values = try? destination.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]) {
                store.hashes[destination.path] = .init(modified: values.contentModificationDate ?? .distantPast,
                                                       size: Int64(values.fileSize ?? 0), hash: entry.hash)
            }
        }
        store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest)
        store.conflicts[key] = nil
        report.received.insert(title(of: key))
    }

    /// A game renamed on another device: renamed here, and its cloud folders
    /// follow (if that device couldn't move them, or two renames crossed).
    func adoptTitle(of remote: RemoteRecord) async {
        await engine.library.updateGame(sha1: remote.key.identifier, metadata: remote.metadata)
        guard let title = remote.metadata["title"] else { return }
        store.titles[remote.key.identifier] = title
        try? await rehome(remote.key.identifier, title: title)
    }

    func fetchGame(_ remote: RemoteRecord, here: Bool) async throws {
        let key = remote.key
        let title = remote.metadata["title"] ?? "a game"
        if here {
            await adoptTitle(of: remote)
        } else {
            guard let entry = remote.files["rom"], let blob = try await lookUpBlob(entry.blob, gameID: key.gameID) else {
                throw SyncError.notYetHere
            }
            guard engine.gameTransfersAllowed else {
                report.waitingForWiFi.insert(title)
                return
            }
            if let free = engine.freeSpace(), free - entry.size < engine.minimumFreeSpace {
                report.noSpace.insert(title)
                return
            }
            let url = scratch.appendingPathComponent(UUID().uuidString)
            let progress = engine.progress
            progress(GameTransferProgress(direction: .receiving, title: title, bytes: 0, total: entry.size))
            try await engine.cloud.get(blob, to: url) { bytes in
                progress(GameTransferProgress(direction: .receiving, title: title, bytes: bytes, total: entry.size))
            }
            guard try FileHash.sha1(of: url) == key.identifier else {
                throw SyncError.server("the downloaded game file didn't match, so it wasn't added")
            }
            try await engine.library.addGame(sha1: key.identifier, from: url, metadata: remote.metadata)
            report.received.insert(title)
        }
        store.agreed[key] = AgreedVersion(version: remote.version, digest: remote.digest)
        store.conflicts[key] = nil
    }

    /// Takes a record deleted on another device off this one (to Sync Backups first).
    func removeHere(_ key: RecordKey, local: LocalRecord) async throws {
        if key.kind == .game {
            await engine.library.removeGame(sha1: key.identifier)
            games[key.identifier] = nil
            return
        }
        guard !engine.library.isOpen(key.gameID) else {
            report.waitingForClose.insert(title(of: key))
            throw SyncError.server("it was deleted on another device; close it to remove it here")
        }
        for url in local.files.values {
            try backUp(url, key: key)
            try? FileManager.default.removeItem(at: url)
        }
    }

    /// "Sync Backups/<time>/<Title>/<file>".
    func backUp(_ url: URL, key: RecordKey) throws {
        let folder = backupFolder.appendingPathComponent(Self.safeName(title(of: key)), isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        // Named as the Files app shows it ("Quest.sav", "State 3 - slot-3.ss"), not by its hash.
        var file = url.lastPathComponent
        if key.kind == .save, let game = games[key.gameID] {
            file = (game.fileName as NSString).deletingPathExtension + "." + url.pathExtension
        }
        let name = key.kind == .state ? "State \(key.slot ?? 0) - \(file)" : file
        try FileManager.default.copyItem(at: url, to: unusedURL(in: folder, named: name))
    }

    static func safeName(_ name: String) -> String {
        name.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
    }
}
