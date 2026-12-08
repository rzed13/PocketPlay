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

    /// Looks up the container; slow the first time, so call it off the main thread.
    static func containerURL() -> URL? {
        FileManager.default.url(forUbiquityContainerIdentifier: containerIdentifier)
    }

    private func folder() throws -> URL {
        guard let container = Self.containerURL() else { throw SyncError.unavailable("iCloud Drive isn't available.") }
        let folder = container.appendingPathComponent("Documents/Saves", isDirectory: true)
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
