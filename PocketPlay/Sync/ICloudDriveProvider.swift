// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Saves in the app's iCloud Drive folder (iCloud Drive > PocketPlay > Saves).
///
/// Uses the app's iCloud container (the iCloud capability in
/// PocketPlay.entitlements). When the device isn't signed in to iCloud, or
/// iCloud Drive is off, `containerURL()` returns nil and the option shows as
/// unavailable.
final class ICloudDriveProvider: SaveSyncProvider {
    /// "iCloud." plus the app's bundle ID, the name Xcode gives the container
    /// when the capability is added, so it follows the bundle ID if that changes.
    static let containerIdentifier = "iCloud." + (Bundle.main.bundleIdentifier ?? "com.pocketplayw5k99ft74j.app")
    let displayName = "iCloud Drive"
    /// The folder inside the container's Documents: "Saves", or "Games" for game files.
    let subfolder: String

    init(subfolder: String = "Saves") {
        self.subfolder = subfolder
    }

    /// Looks up the container; slow the first time, so call it off the main thread.
    static func containerURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)
    }

    private static let accountsKey = "iCloud.accounts"

    /// A short name for the iCloud account signed in now, the same every launch,
    /// or nil when there's none. Apple's identity token can only be compared,
    /// so the tokens seen are kept (archived) with the name given to each.
    static func accountKey(defaults: UserDefaults = .standard) -> String? {
        guard let token = FileManager.default.ubiquityIdentityToken as? NSObject else { return nil }
        var known = defaults.dictionary(forKey: accountsKey) as? [String: Data] ?? [:]
        for (key, data) in known.sorted(by: { $0.key < $1.key }) {
            guard let unarchiver = try? NSKeyedUnarchiver(forReadingFrom: data) else { continue }
            unarchiver.requiresSecureCoding = false
            if let seen = unarchiver.decodeObject(forKey: NSKeyedArchiveRootObjectKey) as? NSObject, seen.isEqual(token) {
                return key
            }
        }
        let archiver = NSKeyedArchiver(requiringSecureCoding: false)
        archiver.encode(token, forKey: NSKeyedArchiveRootObjectKey)
        archiver.finishEncoding()
        let key = SyncStateFiles.accountKey(archiver.encodedData.base64EncodedString())
        known[key] = archiver.encodedData
        defaults.set(known, forKey: accountsKey)
        return key
    }

    private func folder() throws -> URL {
        guard let container = Self.containerURL() else { throw SyncError.unavailable("iCloud Drive isn't available.") }
        let folder = container.appendingPathComponent("Documents/\(subfolder)", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder
    }

    func listSaves() async throws -> [RemoteSave] {
        let folder = try folder()
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
        var saves: [RemoteSave] = []
        for case let url as URL in walker.allObjects {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                // ".X.icloud" isn't on this device yet: ask iCloud for it; it's picked up next sync.
                if name.hasSuffix(".icloud") { try? fm.startDownloadingUbiquitousItem(at: url) }
                continue
            }
            saves.append(Self.remoteSave(at: url, path: Self.relativePath(of: url, in: folder)))
        }
        return saves
    }

    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
        let destination = try folder().appendingPathComponent(path)
        try coordinate(writing: destination) { url in
            try replaceFile(at: url, with: local)
            try FileManager.default.setAttributes([.modificationDate: modified], ofItemAtPath: url.path)
        }
        return Self.remoteSave(at: destination, path: path)
    }

    func remoteFile(at path: String) async throws -> RemoteSave? {
        let url = try folder().appendingPathComponent(path)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return Self.remoteSave(at: url, path: path) }
        // Only a ".X.icloud" stand-in: it's in iCloud but not on this device yet.
        // A coordinated read (download) waits for it.
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard fm.fileExists(atPath: placeholder.path) else { return nil }
        try? fm.startDownloadingUbiquitousItem(at: url)
        return RemoteSave(name: path, modified: .distantPast, id: url.path, revision: "pending", size: nil)
    }

    // MARK: Game files

    /// The game files in the folder, including ones only in iCloud so far (which
    /// aren't downloaded until asked for: they can be large).
    func listFiles() async throws -> [RemoteSave] {
        let folder = try folder()
        let fm = FileManager.default
        var files: [RemoteSave] = []
        for url in try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: [.isDirectoryKey]) {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            var name = url.lastPathComponent
            if name.hasPrefix(".") {
                guard name.hasSuffix(".icloud") else { continue }
                name = String(name.dropFirst().dropLast(".icloud".count))
                let real = folder.appendingPathComponent(name)
                files.append(RemoteSave(name: name, modified: .distantPast, id: real.path, revision: "pending", size: nil))
            } else {
                files.append(Self.remoteSave(at: url, path: name))
            }
        }
        return files
    }

    func uploadFile(_ local: URL, as path: String, replacing existing: RemoteSave?,
                    progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        // Copied file to file; iCloud sends it on from there.
        let stored = try await upload(local, as: path, modified: Date(), replacing: existing)
        progress(stored.size ?? 0)
        return stored
    }

    /// Waits for iCloud to bring the file onto this device, then copies it.
    func downloadFile(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        let url = URL(fileURLWithPath: remote.id)
        let fm = FileManager.default
        try? fm.startDownloadingUbiquitousItem(at: url)
        let keys: Set<URLResourceKey> = [.ubiquitousItemDownloadingStatusKey]
        var waited = 0
        while true {
            var current = url
            current.removeAllCachedResourceValues()
            let status = (try? current.resourceValues(forKeys: keys))?.ubiquitousItemDownloadingStatus
            if status == .current || (status == nil && fm.fileExists(atPath: url.path)) { break }
            guard waited < 30 * 60 else { throw SyncError.server("iCloud is still downloading it. Sync again later.") }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            waited += 1
        }
        try await download(remote, to: local)
        progress((try? local.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0)
        // This device has its own copy in the library now: let iCloud free the container's.
        try? fm.evictUbiquitousItem(at: url)
    }

    func deleteFile(_ remote: RemoteSave) async throws {
        try coordinate(deleting: URL(fileURLWithPath: remote.id))
    }

    /// Lets iCloud free this device's copies of game files it has finished
    /// sending (the library has its own).
    func releaseSentFiles() {
        guard let folder = try? folder(),
              let files = try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil) else { return }
        for url in files where !url.lastPathComponent.hasPrefix(".") && url.lastPathComponent != CloudGameIndex.fileName {
            let values = try? url.resourceValues(forKeys: [.ubiquitousItemIsUploadedKey])
            if values?.ubiquitousItemIsUploaded == true { try? FileManager.default.evictUbiquitousItem(at: url) }
        }
    }

    private func coordinate(deleting url: URL) throws {
        var deleteError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forDeleting, error: &coordinatorError) { url in
            do { try FileManager.default.removeItem(at: url) } catch { deleteError = error }
        }
        if let error = coordinatorError ?? deleteError { throw error }
    }

    private static func relativePath(of url: URL, in folder: URL) -> String {
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return parts.dropFirst(base.count).joined(separator: "/")
    }

    /// A file in the iCloud folder. Its date and size together stand in for a revision.
    private static func remoteSave(at url: URL, path: String) -> RemoteSave {
        let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey])
        let date = values?.contentModificationDate ?? .distantPast
        let size = Int64(values?.fileSize ?? 0)
        return RemoteSave(name: path, modified: date, id: url.path,
                          revision: "\(date.timeIntervalSince1970)-\(size)", size: size)
    }

    func download(_ remote: RemoteSave, to local: URL) async throws {
        let source = URL(fileURLWithPath: remote.id)
        var readError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: source, options: [], error: &coordinatorError) { url in
            do { try replaceFile(at: local, with: url) } catch { readError = error }
        }
        if let error = coordinatorError ?? readError { throw error }
    }

    private func coordinate(writing url: URL, _ body: (URL) throws -> Void) throws {
        var writeError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(writingItemAt: url, options: .forReplacing, error: &coordinatorError) { url in
            do { try body(url) } catch { writeError = error }
        }
        if let error = coordinatorError ?? writeError { throw error }
    }
}

extension ICloudDriveProvider: GameFileProvider {}

enum SyncError: LocalizedError {
    case unavailable(String)
    case notSignedIn
    case server(String)

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .notSignedIn: return "Sign in to Google Drive first."
        case .server(let message): return message
        }
    }
}
