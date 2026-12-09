// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// A file stored by a sync service.
struct RemoteSave: Equatable {
    /// Path inside the service's PocketPlay folder, e.g. "Records/save-<sha1>.json".
    let name: String
    let modified: Date
    /// The service's own handle for the file (a Drive file ID or a path).
    let id: String
    /// Changes whenever the file's content changes (Drive's MD5, or date + size
    /// for a plain folder). "pending" for an iCloud file not on this device yet.
    let revision: String
    let size: Int64?

    static let pendingRevision = "pending"
}

/// One folder of a sync service, with subfolders. Paths use "/".
///
/// Everything sync stores goes through this: Google Drive and iCloud Drive
/// each provide it, and the tests use a folder on disk. Files are copied
/// file to file as they go, never held in memory whole (game files can be
/// gigabytes).
protocol SyncCloud: AnyObject {
    /// Every file under the folder, including ones the service hasn't brought
    /// onto this device yet (their revision is `RemoteSave.pendingRevision`).
    func listAll() async throws -> [RemoteSave]
    /// The files directly in one folder (e.g. "Records"): one listing, not a walk.
    func list(_ folder: String) async throws -> [RemoteSave]
    /// The file at `path` now, or nil: one lookup, not a listing.
    func remoteFile(at path: String) async throws -> RemoteSave?
    /// Copies `local` to `path`; `progress` gets the bytes sent so far.
    func put(_ local: URL, as path: String, replacing existing: RemoteSave?,
             progress: @escaping (Int64) -> Void) async throws -> RemoteSave
    /// Copies a file to `local`, waiting for the service to have it if needed.
    func get(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws
    /// Removes a file (to the service's bin, where it has one).
    func delete(_ remote: RemoteSave) async throws
    /// Moves or renames a file or folder, without copying its contents. Into a
    /// folder that exists already, the contents are moved in one by one.
    /// Nothing there: nothing happens.
    func move(_ path: String, to newPath: String) async throws
}

enum SyncError: LocalizedError {
    case unavailable(String)
    case notSignedIn
    case server(String)
    /// A file another device sent hasn't reached this one yet (iCloud still
    /// bringing it down, or Drive not listing it yet). Tried again next sync.
    case notYetHere

    var errorDescription: String? {
        switch self {
        case .unavailable(let message): return message
        case .notSignedIn: return "Sign in to Google Drive first."
        case .server(let message): return message
        case .notYetHere: return "It hasn't finished arriving from the other device yet. Try again in a minute."
        }
    }
}

// MARK: The services

extension GoogleDriveProvider: SyncCloud {
    func listAll() async throws -> [RemoteSave] { try await listSaves() }
    func list(_ folder: String) async throws -> [RemoteSave] { try await listFolder(folder) }

    func put(_ local: URL, as path: String, replacing existing: RemoteSave?,
             progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        try await uploadFile(local, as: path, replacing: existing, progress: progress)
    }

    func get(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        try await downloadFile(remote, to: local, progress: progress)
    }

    func delete(_ remote: RemoteSave) async throws { try await deleteFile(remote) }
    func move(_ path: String, to newPath: String) async throws { try await moveItem(path, to: newPath) }
}

extension ICloudDriveProvider: SyncCloud {
    /// Walks the folder, listing iCloud's ".name.icloud" stand-ins under their real names.
    func listAll() async throws -> [RemoteSave] { try listEverything() }
    func list(_ folder: String) async throws -> [RemoteSave] { try listEverything(in: folder) }

    func put(_ local: URL, as path: String, replacing existing: RemoteSave?,
             progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        try await uploadFile(local, as: path, replacing: existing, progress: progress)
    }

    func get(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        try await fetch(remote, to: local, progress: progress)
    }

    func delete(_ remote: RemoteSave) async throws { try await deleteFile(remote) }
    func move(_ path: String, to newPath: String) async throws { try moveItem(path, to: newPath) }
}

// MARK: Hashing

enum FileHash {
    /// SHA-1 of a file, read 1 MB at a time: what games are known by (like
    /// most emulators' databases), so the same game file is the same game on
    /// every device whatever it's called.
    static func sha1(of url: URL) throws -> String {
        var hasher = Insecure.SHA1()
        try read(url) { hasher.update(data: $0) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// SHA-256 of a file, read 1 MB at a time: how sync checks file contents.
    static func sha256(of url: URL) throws -> String {
        var hasher = SHA256()
        try read(url) { hasher.update(data: $0) }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    static func sha256(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private static func read(_ url: URL, _ chunk: (Data) -> Void) throws {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        while true {
            let data = try autoreleasepool { try handle.read(upToCount: 1 << 20) }
            guard let data, !data.isEmpty else { break }
            chunk(data)
        }
    }

    /// True for a battery save that holds nothing yet: every byte 0x00 or 0xFF,
    /// as a game writes before the player has saved. Such a file never counts
    /// as progress, so it's never sent over a real save.
    static func isBlank(_ url: URL) -> Bool {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return false }
        defer { try? handle.close() }
        var sawAny = false
        while true {
            guard let data = try? autoreleasepool(invoking: { try handle.read(upToCount: 1 << 16) }),
                  !data.isEmpty else { break }
            sawAny = true
            if data.contains(where: { $0 != 0x00 && $0 != 0xFF }) { return false }
        }
        return sawAny
    }
}

/// Replaces `destination` with a copy of `source`, creating folders as needed.
/// The copy goes to a temporary file beside it first and is then renamed over
/// the old file in one step, so a crash leaves either the old file or the new
/// one, never neither. A hard link to the old file (the Files app's copy)
/// keeps the old content; the Files folder is refreshed afterwards.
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

/// `folder/name`, or `folder/name 2.ext` and so on if that's taken.
func unusedURL(in folder: URL, named name: String) -> URL {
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

func modificationDate(of url: URL) -> Date? {
    (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
}
