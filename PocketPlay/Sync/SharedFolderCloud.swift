// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#if DEBUG
import Foundation

/// Debug builds only: a cloud that is a plain folder, so several simulators on
/// one Mac can sync through the same folder as if it were iCloud Drive.
/// The folder is given at launch: -sync.sharedFolderPath /path/to/folder.
/// -sync.sharedFolderOffline YES makes it (and the app) act as if offline.
final class SharedFolderCloud: SyncCloud {
    static let pathKey = "sync.sharedFolderPath", offlineKey = "sync.sharedFolderOffline"

    static var folderPath: String? { UserDefaults.standard.string(forKey: pathKey) }
    static var isOffline: Bool { UserDefaults.standard.bool(forKey: offlineKey) }

    /// -sync.sharedFolderLatency <seconds>: each request takes that long, like a slow network.
    private func delay() async {
        let latency = UserDefaults.standard.double(forKey: "sync.sharedFolderLatency")
        if latency > 0 { try? await Task.sleep(nanoseconds: UInt64(latency * 1_000_000_000)) }
    }

    private func root() throws -> URL {
        if Self.isOffline { throw SyncError.unavailable("Offline (shared folder test).") }
        guard let path = Self.folderPath else { throw SyncError.unavailable("No shared folder given at launch.") }
        let url = URL(fileURLWithPath: path, isDirectory: true)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    private func remote(_ path: String, in root: URL) -> RemoteSave? {
        let url = root.appendingPathComponent(path)
        guard !url.lastPathComponent.hasPrefix("."), let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]),
              values.isDirectory != true else { return nil }
        let modified = values.contentModificationDate ?? Date()
        let size = Int64(values.fileSize ?? 0)
        return RemoteSave(name: path, modified: modified, id: path,
                          revision: "\(modified.timeIntervalSince1970)-\(size)-\(Self.inode(url))", size: size)
    }

    private static func inode(_ url: URL) -> UInt64 {
        ((try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
    }

    func listAll() async throws -> [RemoteSave] {
        await delay()
        let root = try root()
        guard let walker = FileManager.default.enumerator(atPath: root.path) else { return [] }
        return (walker.allObjects as? [String] ?? []).compactMap { remote($0, in: root) }
    }

    func list(_ folder: String) async throws -> [RemoteSave] {
        await delay()
        let root = try root()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: root.appendingPathComponent(folder).path)) ?? []
        return names.compactMap { remote(folder + "/" + $0, in: root) }
    }

    func remoteFile(at path: String) async throws -> RemoteSave? {
        await delay()
        return remote(path, in: try root())
    }

    func put(_ local: URL, as path: String, replacing existing: RemoteSave?,
             progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        await delay()
        let root = try root()
        // Written beside, then swapped in: a new inode, so the revision always changes.
        try replaceFile(at: root.appendingPathComponent(path), with: local)
        guard let stored = remote(path, in: root) else { throw SyncError.server("The shared folder didn't keep \(path).") }
        progress(stored.size ?? 0)
        return stored
    }

    func get(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        await delay()
        let root = try root()
        guard FileManager.default.fileExists(atPath: root.appendingPathComponent(remote.id).path) else { throw SyncError.notYetHere }
        try replaceFile(at: local, with: root.appendingPathComponent(remote.id))
        progress(remote.size ?? 0)
    }

    func delete(_ remote: RemoteSave) async throws {
        await delay()
        try FileManager.default.removeItem(at: try root().appendingPathComponent(remote.id))
    }

    func move(_ path: String, to newPath: String) async throws {
        await delay()
        let root = try root()
        let fm = FileManager.default
        let source = root.appendingPathComponent(path), destination = root.appendingPathComponent(newPath)
        guard fm.fileExists(atPath: source.path) else { return }
        var isFolder: ObjCBool = false
        if fm.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue {
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                try await move(path + "/" + name, to: newPath + "/" + name)
            }
            try? fm.removeItem(at: source)
            return
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: source, to: destination)
    }
}
#endif
