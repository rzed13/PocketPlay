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

/// Decides which local files take part in sync and where each one lives in the cloud.
///
/// Keys are cloud paths of "primary" files: a game's battery save
/// ("<Game>/<Game>.sav") or a manual save state ("<Game>/States/slot-N.ss").
/// A state's thumbnail and version note travel with it as companions.
protocol SyncCatalog {
    /// Primary files on this device, by key.
    func localItems() -> [String: URL]
    /// Where a primary file that's only in the cloud belongs on this device, or nil to leave it there.
    func localURL(forKey key: String) -> URL?
    /// Whether a cloud file is a primary file this app syncs.
    func isSyncable(_ key: String) -> Bool
    /// True while the file's game is open in the emulator: it may be sent, never replaced.
    /// Asked at the moment of each change, so a game opened mid-sync is respected.
    func isInUse(_ key: String) -> Bool
}

extension SyncCatalog {
    /// Extensions of the files that go with a primary file and are copied whenever it is.
    func companionExtensions(forKey key: String) -> [String] {
        (key as NSString).pathExtension == "ss" ? ["png", "json"] : []
    }
}

/// A file that changed both on this device and on the service since they last agreed.
struct SyncConflict: Identifiable, Codable, Equatable {
    var id: String { name }
    /// The file's key (cloud path).
    let name: String
    let localModified: Date
    let localSize: Int64
    let localHash: String
    let remoteModified: Date
    let remoteSize: Int64?
    let remoteRevision: String

    /// The game folder this belongs to.
    var gameFolder: String { SaveSyncEngine.gameFolder(of: name) }
    /// The save-state slot, or nil for the battery save.
    var stateSlot: Int? {
        let file = (name as NSString).lastPathComponent
        guard file.hasPrefix("slot-"), file.hasSuffix(".ss") else { return nil }
        return Int(file.dropFirst(5).dropLast(3))
    }
}

struct SyncReport {
    var uploaded: [String] = []
    var downloaded: [String] = []
    var skipped: [String] = []
    /// Conflicts that need a decision now.
    var conflicts: [SyncConflict] = []
    /// Conflicts the player already chose to decide later, unchanged since.
    var deferred: [SyncConflict] = []
    var backups = 0

    var summary: String {
        var parts: [String] = []
        if !uploaded.isEmpty { parts.append("sent \(uploaded.count)") }
        if !downloaded.isEmpty { parts.append("received \(downloaded.count)") }
        let waiting = conflicts.count + deferred.count
        if waiting > 0 { parts.append("\(waiting) waiting for you to choose") }
        if parts.isEmpty {
            return skipped.isEmpty ? "Everything is up to date." : "Up to date (skipped \(skipped.count))."
        }
        return "Synced: " + parts.joined(separator: ", ") + "."
    }
}

/// What this device and the service last agreed a file contained.
struct SyncBaseline: Codable, Equatable {
    var hash: String
    var localModified: Date
    var localSize: Int64
    var remoteRevision: String
}

/// Everything the engine remembers between runs, for one service.
struct SyncState: Codable {
    var baselines: [String: SyncBaseline] = [:]
    /// Conflicts the player put off, so they aren't asked again until either side changes.
    var deferred: [String: SyncConflict] = [:]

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

/// Two-way sync of battery saves and save states.
///
/// After every successful sync the engine records what both sides agreed on.
/// Next time, a file that changed on one side only is copied to the other;
/// a file that changed on both sides is a conflict and is left alone until
/// the player picks which copy to keep. The copy that loses is always kept
/// in the backups folder first.
struct SaveSyncEngine {
    enum Choice { case keepLocal, keepRemote }

    let catalog: SyncCatalog
    let backupsFolder: URL
    /// Where the baselines for this service are stored.
    let stateURL: URL
    let provider: SaveSyncProvider

    private struct LocalFile {
        let url: URL
        let modified: Date
        let size: Int64
    }

    func run(now: Date = Date()) async throws -> SyncReport {
        let fm = FileManager.default
        var state = SyncState.load(from: stateURL)
        var report = SyncReport()

        let local = localFiles()
        let listing = try await provider.listSaves()
        var remote: [String: RemoteSave] = [:]
        var companions: [String: RemoteSave] = [:]
        for file in listing {
            if catalog.isSyncable(file.name) {
                // If a service holds duplicates, the newest one counts.
                if let seen = remote[file.name], seen.modified >= file.modified { continue }
                remote[file.name] = file
            } else {
                companions[file.name] = file
            }
        }

        let backupFolder = backupsFolder.appendingPathComponent(Self.stampFormatter.string(from: now), isDirectory: true)
        let scratch = fm.temporaryDirectory.appendingPathComponent("PocketPlay Sync \(UUID().uuidString)", isDirectory: true)
        try fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }

        for key in Set(local.keys).union(remote.keys).sorted() {
            let baseline = state.baselines[key]

            switch (local[key], remote[key]) {
            case (nil, nil):
                break

            case let (file?, nil):
                // Only here (new, or removed from the service): send it.
                let stored = try await upload(key, from: file, replacing: nil, companions: companions)
                state.baselines[key] = try baselineFor(file.url, remote: stored)
                state.deferred[key] = nil
                report.uploaded.append(key)

            case let (nil, remoteFile?):
                if catalog.isInUse(key) { report.skipped.append(key); continue }
                // A state deleted here on purpose, and unchanged there: leave it in the cloud.
                if Self.isState(key), let baseline, baseline.remoteRevision == remoteFile.revision { continue }
                guard let destination = catalog.localURL(forKey: key) else { continue }
                try await download(key, remoteFile, to: destination, companions: companions)
                state.baselines[key] = try baselineFor(destination, remote: remoteFile)
                state.deferred[key] = nil
                report.downloaded.append(key)

            case let (file?, remoteFile?):
                let localHash = try hash(of: file, baseline: baseline)
                let localChanged = baseline.map { $0.hash != localHash } ?? true
                let remoteChanged = baseline.map { $0.remoteRevision != remoteFile.revision } ?? true

                if !localChanged && !remoteChanged {
                    // Same as last time; just refresh the recorded date if it moved.
                    if baseline?.localModified != file.modified {
                        state.baselines[key]?.localModified = file.modified
                    }
                    continue
                }

                if localChanged && !remoteChanged {
                    // Changed here only: the service's copy is the old agreed one.
                    let stored = try await upload(key, from: file, replacing: remoteFile, companions: companions)
                    state.baselines[key] = SyncBaseline(hash: localHash, localModified: file.modified,
                                                        localSize: file.size, remoteRevision: stored.revision)
                    state.deferred[key] = nil
                    report.uploaded.append(key)
                    continue
                }

                if catalog.isInUse(key) { report.skipped.append(key); continue }

                // The service's copy changed (or there's no baseline yet): look at it.
                let fetched = scratch.appendingPathComponent(UUID().uuidString)
                try await provider.download(remoteFile, to: fetched)
                let remoteHash = try Self.sha256(of: fetched)

                if remoteHash == localHash {
                    // Both sides already hold the same file.
                    state.baselines[key] = SyncBaseline(hash: localHash, localModified: file.modified,
                                                        localSize: file.size, remoteRevision: remoteFile.revision)
                    state.deferred[key] = nil
                    continue
                }

                if !localChanged {
                    // Changed on the service only: keep this device's copy, then take theirs.
                    try backUpLocal(key, file.url, into: backupFolder)
                    report.backups += 1
                    try await downloadCompanions(of: key, next: file.url, companions: companions)
                    try replaceFile(at: file.url, with: fetched)
                    try fm.setAttributes([.modificationDate: remoteFile.modified], ofItemAtPath: file.url.path)
                    state.baselines[key] = try baselineFor(file.url, remote: remoteFile)
                    state.deferred[key] = nil
                    report.downloaded.append(key)
                    continue
                }

                // Changed on both sides (or first sync and they differ): the player decides.
                let conflict = SyncConflict(name: key, localModified: file.modified, localSize: file.size,
                                            localHash: localHash, remoteModified: remoteFile.modified,
                                            remoteSize: remoteFile.size ?? Self.size(of: fetched),
                                            remoteRevision: remoteFile.revision)
                if let put = state.deferred[key], put.localHash == localHash, put.remoteRevision == remoteFile.revision {
                    report.deferred.append(put)
                } else {
                    state.deferred[key] = nil
                    report.conflicts.append(conflict)
                }
            }
        }

        // Forget conflicts whose file no longer exists on either side.
        for key in state.deferred.keys where local[key] == nil && remote[key] == nil {
            state.deferred[key] = nil
        }
        try state.save(to: stateURL)
        return report
    }

    /// Settles a conflict by keeping one copy. The other copy goes to the backups folder.
    /// Returns true if this device's file was replaced.
    @discardableResult
    func resolve(_ conflict: SyncConflict, keeping choice: Choice, now: Date = Date()) async throws -> Bool {
        var state = SyncState.load(from: stateURL)
        let key = conflict.name
        let listing = try await provider.listSaves()
        var companions: [String: RemoteSave] = [:]
        for file in listing where !catalog.isSyncable(file.name) { companions[file.name] = file }
        guard let remoteFile = listing.filter({ $0.name == key }).max(by: { $0.modified < $1.modified }) else {
            throw SyncError.server("That save is no longer on \(provider.displayName). Sync again.")
        }
        let backupFolder = backupsFolder.appendingPathComponent(Self.stampFormatter.string(from: now), isDirectory: true)
        let replacedLocal: Bool

        switch choice {
        case .keepLocal:
            guard let file = localFiles()[key] else {
                throw SyncError.server("That save is no longer on this device. Sync again.")
            }
            try await backUpRemote(key, remoteFile, companions: companions, into: backupFolder)
            let stored = try await upload(key, from: file, replacing: remoteFile, companions: companions)
            state.baselines[key] = SyncBaseline(hash: try Self.sha256(of: file.url), localModified: file.modified,
                                                localSize: file.size, remoteRevision: stored.revision)
            replacedLocal = false
        case .keepRemote:
            guard let destination = localFiles()[key]?.url ?? catalog.localURL(forKey: key) else {
                throw SyncError.server("There's nowhere on this device for that save.")
            }
            if FileManager.default.fileExists(atPath: destination.path) {
                try backUpLocal(key, destination, into: backupFolder)
            }
            try await download(key, remoteFile, to: destination, companions: companions)
            state.baselines[key] = try baselineFor(destination, remote: remoteFile)
            replacedLocal = true
        }
        state.deferred[key] = nil
        try state.save(to: stateURL)
        return replacedLocal
    }

    /// Puts a conflict off: it isn't raised again until one of the copies changes.
    func postpone(_ conflict: SyncConflict) throws {
        var state = SyncState.load(from: stateURL)
        state.deferred[conflict.name] = conflict
        try state.save(to: stateURL)
    }

    /// Conflicts put off earlier, for listing in Settings.
    func deferredConflicts() -> [SyncConflict] {
        SyncState.load(from: stateURL).deferred.values.sorted { $0.name < $1.name }
    }

    // MARK: Transfers (a primary file plus its companions)

    private func upload(_ key: String, from file: LocalFile, replacing existing: RemoteSave?,
                        companions: [String: RemoteSave]) async throws -> RemoteSave {
        for ext in catalog.companionExtensions(forKey: key) {
            let url = file.url.deletingPathExtension().appendingPathExtension(ext)
            guard let modified = Self.modified(url) else { continue }
            let companionKey = Self.replacingExtension(of: key, with: ext)
            _ = try await provider.upload(url, as: companionKey, modified: modified, replacing: companions[companionKey])
        }
        // The primary file last, so a half-finished upload never looks complete.
        return try await provider.upload(file.url, as: key, modified: file.modified, replacing: existing)
    }

    private func download(_ key: String, _ remoteFile: RemoteSave, to destination: URL,
                          companions: [String: RemoteSave]) async throws {
        try await downloadCompanions(of: key, next: destination, companions: companions)
        try await provider.download(remoteFile, to: destination)
        try FileManager.default.setAttributes([.modificationDate: remoteFile.modified], ofItemAtPath: destination.path)
    }

    private func downloadCompanions(of key: String, next destination: URL, companions: [String: RemoteSave]) async throws {
        for ext in catalog.companionExtensions(forKey: key) {
            let local = destination.deletingPathExtension().appendingPathExtension(ext)
            if let remote = companions[Self.replacingExtension(of: key, with: ext)] {
                try await provider.download(remote, to: local)
            } else {
                // Don't leave the old thumbnail or note next to a different state.
                try? FileManager.default.removeItem(at: local)
            }
        }
    }

    // MARK: Backups: "Sync Backups/<time>/<Game>/[States/]iPhone - <file>"

    private func backUpLocal(_ key: String, _ url: URL, into folder: URL) throws {
        let fm = FileManager.default
        for ext in [""] + catalog.companionExtensions(forKey: key) {
            let source = ext.isEmpty ? url : url.deletingPathExtension().appendingPathExtension(ext)
            guard fm.fileExists(atPath: source.path) else { continue }
            let name = ext.isEmpty ? key : Self.replacingExtension(of: key, with: ext)
            try fm.copyItem(at: source, to: backupURL(for: name, label: "iPhone", in: folder))
        }
    }

    private func backUpRemote(_ key: String, _ remoteFile: RemoteSave, companions: [String: RemoteSave],
                              into folder: URL) async throws {
        try await provider.download(remoteFile, to: backupURL(for: key, label: "Cloud", in: folder))
        for ext in catalog.companionExtensions(forKey: key) {
            let companionKey = Self.replacingExtension(of: key, with: ext)
            if let remote = companions[companionKey] {
                try await provider.download(remote, to: backupURL(for: companionKey, label: "Cloud", in: folder))
            }
        }
    }

    private func backupURL(for key: String, label: String, in folder: URL) -> URL {
        let directory = (key as NSString).deletingLastPathComponent
        let target = directory.isEmpty ? folder : folder.appendingPathComponent(directory, isDirectory: true)
        try? FileManager.default.createDirectory(at: target, withIntermediateDirectories: true)
        return Self.unusedURL(in: target, named: label + " - " + (key as NSString).lastPathComponent)
    }

    // MARK: Helpers

    static func gameFolder(of key: String) -> String {
        key.split(separator: "/").first.map(String.init) ?? key
    }

    static func isState(_ key: String) -> Bool { (key as NSString).pathExtension == "ss" }

    static func replacingExtension(of key: String, with ext: String) -> String {
        ((key as NSString).deletingPathExtension as NSString).appendingPathExtension(ext) ?? key
    }

    private func localFiles() -> [String: LocalFile] {
        var files: [String: LocalFile] = [:]
        for (key, url) in catalog.localItems() {
            guard let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let modified = values.contentModificationDate else { continue }
            files[key] = LocalFile(url: url, modified: modified, size: Int64(values.fileSize ?? 0))
        }
        return files
    }

    /// The local file's hash, reusing the baseline's when the file hasn't been touched.
    private func hash(of file: LocalFile, baseline: SyncBaseline?) throws -> String {
        if let baseline, baseline.localModified == file.modified, baseline.localSize == file.size {
            return baseline.hash
        }
        return try Self.sha256(of: file.url)
    }

    private func baselineFor(_ localURL: URL, remote: RemoteSave) throws -> SyncBaseline {
        let values = try localURL.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        return SyncBaseline(hash: try Self.sha256(of: localURL),
                            localModified: values.contentModificationDate ?? .distantPast,
                            localSize: Int64(values.fileSize ?? 0), remoteRevision: remote.revision)
    }

    private static func modified(_ url: URL) -> Date? {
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

    private static func size(of url: URL) -> Int64? {
        (try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize).flatMap { $0 }.map(Int64.init)
    }

    static let stampFormatter: DateFormatter = {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH.mm.ss"
        return f
    }()
}

/// Replaces `destination` with `source`, creating folders as needed.
func replaceFile(at destination: URL, with source: URL) throws {
    let fm = FileManager.default
    try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
    if fm.fileExists(atPath: destination.path) { try fm.removeItem(at: destination) }
    try fm.copyItem(at: source, to: destination)
}
