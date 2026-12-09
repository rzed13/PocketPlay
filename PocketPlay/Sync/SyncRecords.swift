// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// Sync works in records, the way Delta's sync does: each game, each game's
// battery save and each save state is one record, with the files that travel
// together. Records are known by the game's SHA-1, never by a file name, so a
// game called something else on another device is still the same game.
//
// In the cloud (Google Drive › PocketPlay Sync, or iCloud Drive › PocketPlay › Sync):
//
//     Records/<kind>-<identifier>.json         the record: version, files, who saved it
//     Files/<kind>-<identifier>-<file>-<hash>  each file's content, named by its hash
//     History/<kind>-<identifier>/v<N>.json    the last few versions of the record
//
// File contents are never written over: a new version of a file is a new
// blob, so an older version of a record can always be restored.

enum RecordKind: String, Codable, CaseIterable, Comparable {
    case game, save, state, cheats, extras

    /// Games first, so a game fetched in a sync has its saves fetched in the same sync.
    private var order: Int { [.game: 0, .save: 1, .state: 2, .cheats: 3, .extras: 4][self]! }
    static func < (a: RecordKind, b: RecordKind) -> Bool { a.order < b.order }

    /// The cloud folder its files go in, named as in the Files app.
    var cloudFolder: String { [.game: "ROMs", .save: "Saves", .state: "States", .cheats: "Cheats", .extras: "Extras"][self]! }
    static let cloudFolders: Set<String> = ["ROMs", "Saves", "States", "Cheats", "Extras"]
}

/// "game-<sha1>", "save-<sha1>", "state-<sha1>-<slot>".
struct RecordKey: Hashable, Codable, Comparable, CustomStringConvertible {
    let kind: RecordKind
    let identifier: String

    init(_ kind: RecordKind, _ identifier: String) {
        self.kind = kind
        self.identifier = identifier
    }

    init?(_ string: String) {
        guard let dash = string.firstIndex(of: "-"), let kind = RecordKind(rawValue: String(string[..<dash])) else { return nil }
        self.kind = kind
        identifier = String(string[string.index(after: dash)...])
        guard !identifier.isEmpty else { return nil }
    }

    static func game(_ sha1: String) -> RecordKey { RecordKey(.game, sha1) }
    static func save(_ sha1: String) -> RecordKey { RecordKey(.save, sha1) }
    static func state(_ sha1: String, slot: Int) -> RecordKey { RecordKey(.state, "\(sha1)-\(slot)") }
    static func cheats(_ sha1: String) -> RecordKey { RecordKey(.cheats, sha1) }
    /// Favorite, settings and patches (GameExtras).
    static func extras(_ sha1: String) -> RecordKey { RecordKey(.extras, sha1) }

    var description: String { "\(kind.rawValue)-\(identifier)" }
    /// The game this record belongs to.
    var gameID: String { kind == .state ? String(identifier.split(separator: "-").first ?? "") : identifier }
    var slot: Int? { kind == .state ? identifier.split(separator: "-").last.flatMap { Int($0) } : nil }

    var recordPath: String { "Records/\(self).json" }
    var historyFolder: String { "History/\(self)" }
    /// Where a file of this record goes in the cloud, in folders named as in the
    /// Files app: "Saves/Quest (a1b2c3)/save-<hash>.sav". The folder name is only
    /// for people looking; records say where each file is, and everything is
    /// matched by SHA-1. (Records from before this were kept in "Files/".)
    func blobPath(file: String, hash: String, folder: String) -> String {
        let name: String
        switch kind {
        case .game: name = "game-\(hash.prefix(12)).\(file == "rom" ? "rom" : file)"
        case .save: name = "save-\(hash.prefix(12)).\(file)"
        case .state: name = "slot-\(slot ?? 0)-\(hash.prefix(12)).\(file)"
        case .cheats: name = "cheats-\(hash.prefix(12)).\(file)"
        case .extras: name = "extras-\(hash.prefix(12)).\(file)"
        }
        return "\(kind.cloudFolder)/\(folder)/\(name)"
    }

    /// A game's folder name in the cloud.
    static func folderName(title: String, sha1: String) -> String {
        "\(GameLibrary.safeName(title)) (\(sha1.prefix(6)))"
    }

    static func < (a: RecordKey, b: RecordKey) -> Bool {
        a.kind != b.kind ? a.kind < b.kind : a.identifier < b.identifier
    }

    init(from decoder: Decoder) throws {
        let text = try decoder.singleValueContainer().decode(String.self)
        guard let key = RecordKey(text) else {
            throw DecodingError.dataCorrupted(.init(codingPath: decoder.codingPath, debugDescription: "Not a record key: \(text)"))
        }
        self = key
    }

    func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        try container.encode(description)
    }
}

/// One file of a record in the cloud.
struct RecordFile: Codable, Equatable {
    var hash: String
    var size: Int64
    /// Its path in the cloud folder.
    var blob: String
}

/// A record as stored in the cloud.
struct RemoteRecord: Codable, Equatable {
    var key: RecordKey
    /// Goes up by one every time any device sends the record.
    var version: Int
    var device: String
    /// When the content was saved on that device.
    var savedAt: Date
    var files: [String: RecordFile]
    /// For a game: its title, platform and file name. Empty for saves and states.
    var metadata: [String: String]
    /// Set when the record was deleted (on every device). Its files stay in the
    /// cloud for 30 days so it can be restored.
    var deletedAt: Date?

    /// What the content is: the files and metadata, not who sent it or when.
    var digest: String { RemoteRecord.digest(files: files.mapValues(\.hash), metadata: metadata) }

    static func digest(files: [String: String], metadata: [String: String]) -> String {
        let lines = files.sorted { $0.key < $1.key }.map { "f:\($0.key)=\($0.value)" }
            + metadata.sorted { $0.key < $1.key }.map { "m:\($0.key)=\($0.value)" }
        return FileHash.sha256(Data(lines.joined(separator: "\n").utf8))
    }

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) -> RemoteRecord? {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try? decoder.decode(RemoteRecord.self, from: data)
    }

    /// As it reads back from the cloud (dates to the second), so copies compare equal.
    var normalized: RemoteRecord { (try? encoded()).flatMap(Self.decode) ?? self }
}

/// What this device last agreed with the cloud for a record.
struct AgreedVersion: Codable, Equatable {
    var version: Int
    var digest: String
}

/// A record changed here and in the cloud since they last agreed, and the
/// copies differ. Nothing is changed until the player picks one.
struct SyncConflict: Codable, Equatable, Identifiable {
    var key: RecordKey
    var localSavedAt: Date
    var cloudDevice: String
    var cloudSavedAt: Date
    var cloudVersion: Int
    var id: String { key.description }
}

/// What this device remembers about one service and account: one JSON file,
/// written whole and atomically after every change. A few hundred records
/// at most, so a database would add nothing but a dependency.
struct SyncStore: Codable {
    var agreed: [RecordKey: AgreedVersion] = [:]
    var conflicts: [RecordKey: SyncConflict] = [:]
    /// Each record's JSON as last read, by the cloud file's revision, so an
    /// unchanged record isn't downloaded again.
    var records: [RecordKey: CachedRecord] = [:]
    /// Hashes of local files by path, reused while the file's date and size are unchanged.
    var hashes: [String: CachedHash] = [:]
    /// The cloud's change marker as of this device's last full look.
    var seenMarker: String?
    /// The name this device last registered under in Devices/.
    var registeredAs: String?
    /// A sync has fetched everything the cloud had since sync was set up here.
    var setUp = false
    /// Something was sent and Changes.json hasn't been rewritten for it yet.
    var markerOwed = false
    /// Each game's title as of the last sync here, to tell when it was renamed here.
    var titles: [String: String] = [:]

    struct CachedRecord: Codable { var revision: String; var record: RemoteRecord }
    struct CachedHash: Codable { var modified: Date; var size: Int64; var hash: String }

    static func load(from url: URL) -> SyncStore {
        guard let data = try? Data(contentsOf: url) else { return SyncStore() }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return (try? decoder.decode(SyncStore.self, from: data)) ?? SyncStore()
    }

    func save(to url: URL) throws {
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(self).write(to: url, options: .atomic)
    }

    init() {}

    // Dictionaries keyed by RecordKey are stored with string keys.
    private enum CodingKeys: String, CodingKey { case agreed, conflicts, records, hashes, seenMarker, registeredAs, setUp, markerOwed, titles }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        func keyed<T: Decodable>(_ key: CodingKeys) throws -> [RecordKey: T] {
            let raw = try c.decodeIfPresent([String: T].self, forKey: key) ?? [:]
            return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in RecordKey(k).map { ($0, v) } })
        }
        agreed = try keyed(.agreed)
        conflicts = try keyed(.conflicts)
        records = try keyed(.records)
        hashes = try c.decodeIfPresent([String: CachedHash].self, forKey: .hashes) ?? [:]
        seenMarker = try c.decodeIfPresent(String.self, forKey: .seenMarker)
        registeredAs = try c.decodeIfPresent(String.self, forKey: .registeredAs)
        setUp = try c.decodeIfPresent(Bool.self, forKey: .setUp) ?? false
        markerOwed = try c.decodeIfPresent(Bool.self, forKey: .markerOwed) ?? false
        titles = try c.decodeIfPresent([String: String].self, forKey: .titles) ?? [:]
    }

    func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        func raw<T>(_ d: [RecordKey: T]) -> [String: T] {
            Dictionary(uniqueKeysWithValues: d.map { ($0.key.description, $0.value) })
        }
        try c.encode(raw(agreed), forKey: .agreed)
        try c.encode(raw(conflicts), forKey: .conflicts)
        try c.encode(raw(records), forKey: .records)
        try c.encode(hashes, forKey: .hashes)
        try c.encodeIfPresent(seenMarker, forKey: .seenMarker)
        try c.encodeIfPresent(registeredAs, forKey: .registeredAs)
        try c.encode(setUp, forKey: .setUp)
        try c.encode(markerOwed, forKey: .markerOwed)
        try c.encode(titles, forKey: .titles)
    }
}

/// Records the player deleted on this device, waiting to be deleted in the
/// cloud too. Kept 30 days (as long as the cloud keeps a deleted record), so
/// a service chosen later still learns of them. One file for all services.
final class PendingDeletions: @unchecked Sendable {
    static let shared = PendingDeletions(url: SyncStateFiles.defaultFolder.appendingPathComponent("deletions.json"))
    static let lifetime: TimeInterval = 30 * 24 * 3600

    let url: URL
    private let lock = NSLock()

    init(url: URL) { self.url = url }

    var all: [RecordKey: Date] {
        lock.withLock { read() }
    }

    func add(_ keys: [RecordKey], at date: Date = Date()) {
        lock.withLock {
            var current = read()
            for key in keys { current[key] = date }
            write(current)
        }
    }

    func remove(_ keys: [RecordKey]) {
        lock.withLock {
            var current = read()
            for key in keys { current[key] = nil }
            write(current)
        }
    }

    func prune(now: Date = Date()) {
        lock.withLock {
            let current = read()
            let kept = current.filter { now.timeIntervalSince($0.value) < Self.lifetime }
            if kept.count != current.count { write(kept) }
        }
    }

    private func read() -> [RecordKey: Date] {
        guard let data = try? Data(contentsOf: url),
              let raw = try? JSONDecoder().decode([String: Date].self, from: data) else { return [:] }
        return Dictionary(uniqueKeysWithValues: raw.compactMap { k, v in RecordKey(k).map { ($0, v) } })
    }

    private func write(_ entries: [RecordKey: Date]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let raw = Dictionary(uniqueKeysWithValues: entries.map { ($0.key.description, $0.value) })
        try? JSONEncoder().encode(raw).write(to: url, options: .atomic)
    }
}

/// Where a deleted game goes, on this and every other device.
enum DeletePolicy {
    /// Like Delta: deleting a game deletes it, its save and its states on every
    /// device (each keeps a copy in Sync Backups, and the cloud keeps the
    /// record for 30 days to restore). False: a delete is for this device only.
    static let deletesEverywhere = true
}

/// Changes.json in the cloud: rewritten, last, by every sync that sends
/// anything. A device that finds the one it last saw knows nothing changed.
struct ChangeMarker: Codable, Equatable {
    static let path = "Changes.json"
    /// New for every write, so two devices writing at once never look alike.
    var id: String
    var deviceID: String
    var device: String
    var time: Date

    func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    static func decode(_ data: Data) throws -> ChangeMarker {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(ChangeMarker.self, from: data)
    }
}
