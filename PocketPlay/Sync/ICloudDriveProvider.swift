// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Sync in the app's iCloud Drive folder (iCloud Drive > PocketPlay > Sync).
///
/// Uses the app's iCloud container (the iCloud capability in
/// PocketPlay.entitlements). When the device isn't signed in to iCloud, or
/// iCloud Drive is off, `containerURL()` returns nil and the option shows as
/// unavailable.
final class ICloudDriveProvider {
    /// "iCloud." plus the app's bundle ID, the name Xcode gives the container
    /// when the capability is added, so it follows the bundle ID if that changes.
    static let containerIdentifier = "iCloud." + (Bundle.main.bundleIdentifier ?? "com.pocketplayw5k99ft74j.app")
    let displayName = "iCloud Drive"
    /// The folder inside the container's Documents: "Sync", or "Saves" where
    /// earlier builds kept saves.
    let subfolder: String

    init(subfolder: String = "Sync") {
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

    /// Every file under the folder. A ".name.icloud" stand-in (in iCloud, not on
    /// this device yet) is listed under its real name as pending, and iCloud is
    /// asked for it.
    /// With `subfolder`, only the files directly in it.
    func listEverything(in subfolder: String? = nil) throws -> [RemoteSave] {
        let folder = try folder()
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.contentModificationDateKey, .fileSizeKey, .isDirectoryKey]
        let urls: [URL]
        if let subfolder {
            urls = (try? fm.contentsOfDirectory(at: folder.appendingPathComponent(subfolder, isDirectory: true),
                                                includingPropertiesForKeys: keys)) ?? []
        } else {
            guard let walker = fm.enumerator(at: folder, includingPropertiesForKeys: keys) else { return [] }
            urls = walker.allObjects.compactMap { $0 as? URL }
        }
        var files: [RemoteSave] = []
        for url in urls {
            if (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true { continue }
            let name = url.lastPathComponent
            if name.hasPrefix(".") {
                guard name.hasSuffix(".icloud") else { continue }
                let real = url.deletingLastPathComponent()
                    .appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                try? fm.startDownloadingUbiquitousItem(at: real)
                files.append(RemoteSave(name: Self.relativePath(of: real, in: folder), modified: .distantPast,
                                        id: real.path, revision: RemoteSave.pendingRevision, size: nil))
            } else {
                files.append(Self.remoteSave(at: url, path: Self.relativePath(of: url, in: folder)))
            }
        }
        return files
    }

    func remoteFile(at path: String) async throws -> RemoteSave? {
        let url = try folder().appendingPathComponent(path)
        let fm = FileManager.default
        if fm.fileExists(atPath: url.path) { return Self.remoteSave(at: url, path: path) }
        // Only a ".X.icloud" stand-in: it's in iCloud but not on this device yet.
        let placeholder = url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).icloud")
        guard fm.fileExists(atPath: placeholder.path) else { return nil }
        try? fm.startDownloadingUbiquitousItem(at: url)
        return RemoteSave(name: path, modified: .distantPast, id: url.path, revision: RemoteSave.pendingRevision, size: nil)
    }

    func uploadFile(_ local: URL, as path: String, replacing existing: RemoteSave?,
                    progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        // Copied file to file; iCloud sends it on from there.
        let destination = try folder().appendingPathComponent(path)
        try coordinate(writing: destination) { url in try replaceFile(at: url, with: local) }
        let stored = Self.remoteSave(at: destination, path: path)
        progress(stored.size ?? 0)
        return stored
    }

    /// Waits for iCloud to bring the file onto this device, then copies it.
    func fetch(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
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
            // Not here within a few seconds: left for the next sync, which asks again.
            guard waited < 20 else { throw SyncError.notYetHere }
            try await Task.sleep(nanoseconds: 1_000_000_000)
            waited += 1
        }
        var readError: Error?
        var coordinatorError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: url, options: [], error: &coordinatorError) { url in
            do { try replaceFile(at: local, with: url) } catch { readError = error }
        }
        if let error = coordinatorError ?? readError { throw error }
        progress((try? local.resourceValues(forKeys: [.fileSizeKey]))?.fileSize.map(Int64.init) ?? 0)
    }

    func deleteFile(_ remote: RemoteSave) async throws {
        try coordinate(deleting: URL(fileURLWithPath: remote.id))
    }

    /// Lets iCloud free this device's copies of large files it has finished
    /// sending or fetching (the library has its own copy).
    func releaseLargeFiles(minimumSize: Int = 8 << 20) {
        guard let folder = try? folder(),
              let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: [.fileSizeKey]) else { return }
        for case let url as URL in walker.allObjects where !url.lastPathComponent.hasPrefix(".") {
            let values = try? url.resourceValues(forKeys: [.fileSizeKey, .ubiquitousItemIsUploadedKey])
            guard (values?.fileSize ?? 0) >= minimumSize, values?.ubiquitousItemIsUploaded == true else { continue }
            try? FileManager.default.evictUbiquitousItem(at: url)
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

    /// Moves or renames a file or folder in place (iCloud moves it on the other devices too).
    func moveItem(_ path: String, to newPath: String) throws {
        let root = try folder()
        let source = root.appendingPathComponent(path), destination = root.appendingPathComponent(newPath)
        let fm = FileManager.default
        let placeholder = source.deletingLastPathComponent().appendingPathComponent(".\(source.lastPathComponent).icloud")
        guard fm.fileExists(atPath: source.path) || fm.fileExists(atPath: placeholder.path) else { return }
        var isFolder: ObjCBool = false
        if fm.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue {
            for name in (try? fm.contentsOfDirectory(atPath: source.path)) ?? [] {
                let real = name.hasPrefix(".") && name.hasSuffix(".icloud") ? String(name.dropFirst().dropLast(".icloud".count)) : name
                try moveItem(path + "/" + real, to: newPath + "/" + real)
            }
            if (try? fm.contentsOfDirectory(atPath: source.path))?.isEmpty == true { try? fm.removeItem(at: source) }
            return
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try Self.coordinatedMove(source, to: destination)
    }

    /// Moves a file or folder with file coordination. The move is announced on the
    /// same coordinator, inside its block: announced on any other, Foundation raises
    /// an exception and the app ends (every rename with iCloud sync crashed in 0.10.0).
    static func coordinatedMove(_ source: URL, to destination: URL) throws {
        var moveError: Error?
        var coordinatorError: NSError?
        let coordinator = NSFileCoordinator()
        coordinator.coordinate(writingItemAt: source, options: .forMoving,
                               writingItemAt: destination, options: .forReplacing, error: &coordinatorError) { from, to in
            do {
                coordinator.item(at: from, willMoveTo: to)
                try FileManager.default.moveItem(at: from, to: to)
                coordinator.item(at: from, didMoveTo: to)
            } catch { moveError = error }
        }
        if let error = coordinatorError ?? moveError { throw error }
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
