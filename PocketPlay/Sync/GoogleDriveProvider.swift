// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AuthenticationServices
import CryptoKit
import Foundation
import Security
import UIKit

/// Google Drive settings. Create an "iOS" OAuth client in Google Cloud Console
/// (APIs & Services > Credentials) for this app's bundle ID, enable the Google
/// Drive API, and paste the client ID here. Until then the option shows
/// "Not configured".
enum GoogleDriveConfig {
    static let clientID = "1086529071460-g4kiktsstbghdht6flkcs7hpqmab9dua.apps.googleusercontent.com"
    /// Access only to files this app creates (its own folders).
    static let scope = "https://www.googleapis.com/auth/drive.file"
    /// Games, saves and states, with their history.
    static let folderName = "PocketPlay Sync"
    /// Where earlier builds kept saves (one folder per game); read once to bring them over.
    static let oldSavesFolderName = "PocketPlay Saves"

    static var isConfigured: Bool { !clientID.isEmpty }
    /// Google's iOS clients use the reversed client ID as the redirect scheme.
    static var redirectScheme: String {
        clientID.components(separatedBy: ".").reversed().joined(separator: ".")
    }
    static var redirectURI: String { "\(redirectScheme):/oauth2redirect" }
}

/// A "PocketPlay Sync" folder in the user's Google Drive, using
/// Google's OAuth sign-in (with PKCE) and the Drive REST API directly.
final class GoogleDriveProvider: NSObject {
    let displayName = "Google Drive"

    private static let keychainService = "PocketPlay.GoogleDrive"
    private static let emailKey = "googleDriveEmail"

    /// The Drive folder this provider works in.
    let rootName: String

    init(rootName: String = GoogleDriveConfig.folderName) {
        self.rootName = rootName
        super.init()
    }

    // The access token and any refresh under way, under `tokenLock`: several
    // sync requests can ask for a token at once. Shared by the saves and games
    // providers, which use the same sign-in.
    private static let tokenLock = NSLock()
    private static var accessToken: String?
    private static var accessTokenExpiry = Date.distantPast
    private static var refreshing: Task<String, Error>?
    private var folderID: String?
    /// Subfolders of "PocketPlay Saves" by path, e.g. "Pokemon Yellow/States".
    private var folderIDs: [String: String] = [:]
    private var authSession: ASWebAuthenticationSession?

    var isSignedIn: Bool { Self.refreshToken != nil }
    var accountEmail: String? { UserDefaults.standard.string(forKey: Self.emailKey) }

    // MARK: Sign in / out

    @MainActor
    func signIn() async throws {
        guard GoogleDriveConfig.isConfigured else { throw SyncError.unavailable("Google Drive isn't set up in this build.") }
        let verifier = Self.randomString(64)
        let challenge = Self.base64URL(Data(SHA256.hash(data: Data(verifier.utf8))))
        // Comes back with the answer, so an answer to some other sign-in is refused.
        let state = Self.randomString(32)
        var components = URLComponents(string: "https://accounts.google.com/o/oauth2/v2/auth")!
        components.queryItems = [
            .init(name: "client_id", value: GoogleDriveConfig.clientID),
            .init(name: "redirect_uri", value: GoogleDriveConfig.redirectURI),
            .init(name: "response_type", value: "code"),
            .init(name: "scope", value: GoogleDriveConfig.scope),
            .init(name: "code_challenge", value: challenge),
            .init(name: "code_challenge_method", value: "S256"),
            .init(name: "state", value: state),
        ]
        let callback: URL = try await withCheckedThrowingContinuation { continuation in
            let session = ASWebAuthenticationSession(url: components.url!, callbackURLScheme: GoogleDriveConfig.redirectScheme) { url, error in
                if let url { continuation.resume(returning: url) } else {
                    continuation.resume(throwing: error ?? SyncError.server("Sign-in was cancelled."))
                }
            }
            session.presentationContextProvider = self
            authSession = session
            session.start()
        }
        let code = try Self.signInCode(from: callback, state: state)
        let tokens = try await tokenRequest([
            "grant_type": "authorization_code",
            "code": code,
            "code_verifier": verifier,
        ])
        guard let refresh = tokens["refresh_token"] as? String else { throw SyncError.server("Google didn't return a refresh token.") }
        Self.refreshToken = refresh
        store(tokens)
        UserDefaults.standard.removeObject(forKey: Self.emailKey)
        await fetchAccountEmail()
    }

    /// Looks up which account is signed in: sync remembers each account's saves separately.
    func fetchAccountEmail() async {
        if let about = try? await json(request(path: "drive/v3/about?fields=user(emailAddress)")),
           let user = about["user"] as? [String: Any], let email = user["emailAddress"] as? String {
            UserDefaults.standard.set(email, forKey: Self.emailKey)
        }
    }

    func signOut() {
        if let token = Self.refreshToken {
            var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/revoke?token=\(token)")!)
            request.httpMethod = "POST"
            URLSession.shared.dataTask(with: request).resume()
        }
        Self.refreshToken = nil
        Self.tokenLock.withLock {
            Self.accessToken = nil
            Self.refreshing = nil
        }
        forgetFolders()
        UserDefaults.standard.removeObject(forKey: Self.emailKey)
    }

    /// Forgets folder IDs, which belong to the account signed in.
    func forgetFolders() {
        folderID = nil
        folderIDs = [:]
    }

    // MARK: Files

    func listSaves() async throws -> [RemoteSave] {
        let root = try await folderIdentifier()
        var saves: [RemoteSave] = []
        var folders: [(id: String, path: String)] = [(root, "")]
        // Walk the game folders and their States folders.
        while let folder = folders.popLast() {
            for file in try await children(of: folder.id) {
                guard let name = file["name"] as? String, let id = file["id"] as? String else { continue }
                let path = folder.path.isEmpty ? name : folder.path + "/" + name
                if file["mimeType"] as? String == Self.folderType {
                    folderIDs[path] = id
                    folders.append((id, path))
                } else if let save = Self.remoteSave(from: file, path: path) {
                    saves.append(save)
                }
            }
        }
        return saves
    }

    /// The files directly in one folder, without walking its subfolders.
    func listFolder(_ path: String) async throws -> [RemoteSave] {
        guard let id = try await folder(at: path, create: false) else { return [] }
        return try await children(of: id).compactMap { file in
            guard file["mimeType"] as? String != Self.folderType, let name = file["name"] as? String else { return nil }
            return Self.remoteSave(from: file, path: path + "/" + name)
        }
    }

    /// Moves or renames a file or folder by changing its name and parent: its
    /// contents stay where Drive keeps them, nothing is uploaded again.
    func moveItem(_ path: String, to newPath: String) async throws {
        let id: String
        var isFolder = false
        if let folderID = try await folder(at: path, create: false) {
            id = folderID
            isFolder = true
        } else if let file = try await remoteFile(at: path) {
            id = file.id
        } else {
            return
        }
        if isFolder, try await folder(at: newPath, create: false) != nil {
            for child in try await children(of: id) {
                guard let name = child["name"] as? String else { continue }
                try await moveItem(path + "/" + name, to: newPath + "/" + name)
            }
            return
        }
        let oldParent = try await folder(at: (path as NSString).deletingLastPathComponent)
        let newParent = try await folder(at: (newPath as NSString).deletingLastPathComponent)
        let body = try JSONSerialization.data(withJSONObject: ["name": (newPath as NSString).lastPathComponent])
        var endpoint = "drive/v3/files/\(id)?fields=id"
        if oldParent != newParent { endpoint += "&addParents=\(newParent)&removeParents=\(oldParent)" }
        _ = try await json(request(path: endpoint, method: "PATCH", body: body, contentType: "application/json"))
        for key in folderIDs.keys where key == path || key.hasPrefix(path + "/") { folderIDs[key] = nil }
        if isFolder { folderIDs[newPath] = id }
    }

    private func children(of folder: String) async throws -> [[String: Any]] {
        let query = "'\(folder)' in parents and trashed=false"
        var files: [[String: Any]] = []
        var pageToken: String?
        repeat {
            var path = "drive/v3/files?pageSize=1000&fields=nextPageToken,files(\(Self.fileFields),mimeType)&q=" + Self.escape(query)
            if let pageToken { path += "&pageToken=" + Self.escape(pageToken) }
            let result = try await json(request(path: path))
            files += result["files"] as? [[String: Any]] ?? []
            pageToken = result["nextPageToken"] as? String
        } while pageToken != nil
        return files
    }

    private func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
        var metadata: [String: Any] = ["modifiedTime": Self.formatDate(modified)]
        let endpoint: String, method: String
        if let existing {
            endpoint = "upload/drive/v3/files/\(existing.id)?uploadType=multipart&fields=\(Self.fileFields)"
            method = "PATCH"
        } else {
            metadata["name"] = (path as NSString).lastPathComponent
            metadata["parents"] = [try await folder(at: (path as NSString).deletingLastPathComponent)]
            endpoint = "upload/drive/v3/files?uploadType=multipart&fields=\(Self.fileFields)"
            method = "POST"
        }
        let boundary = "pocketplay-\(UUID().uuidString)"
        var body = Data()
        body.append("--\(boundary)\r\nContent-Type: application/json; charset=UTF-8\r\n\r\n".data(using: .utf8)!)
        body.append(try JSONSerialization.data(withJSONObject: metadata))
        body.append("\r\n--\(boundary)\r\nContent-Type: application/octet-stream\r\n\r\n".data(using: .utf8)!)
        body.append(try Data(contentsOf: local))
        body.append("\r\n--\(boundary)--\r\n".data(using: .utf8)!)
        let stored = try await json(request(path: endpoint, method: method, body: body,
                                            contentType: "multipart/related; boundary=\(boundary)"))
        guard let save = Self.remoteSave(from: stored, path: path) else {
            throw SyncError.server("Google Drive didn't confirm the upload of \(path).")
        }
        return save
    }

    private static let folderType = "application/vnd.google-apps.folder"

    func remoteFile(at path: String) async throws -> RemoteSave? {
        guard let parent = try await folder(at: (path as NSString).deletingLastPathComponent, create: false) else {
            return nil
        }
        let name = (path as NSString).lastPathComponent
        let query = "'\(parent)' in parents and name='\(Self.quoted(name))' and trashed=false"
        let found = try await json(request(path: "drive/v3/files?fields=files(\(Self.fileFields))&q=" + Self.escape(query)))
        // If Drive holds duplicates, the newest one counts, as in a listing.
        return (found["files"] as? [[String: Any]] ?? [])
            .compactMap { Self.remoteSave(from: $0, path: path) }
            .max { $0.modified < $1.modified }
    }

    /// The Drive ID of a folder inside "PocketPlay Saves", creating it (and its parents) if needed.
    private func folder(at path: String) async throws -> String {
        try await folder(at: path, create: true)!
    }

    /// The Drive ID of a folder inside "PocketPlay Saves"; if it doesn't exist,
    /// creates it (and its parents) or returns nil.
    private func folder(at path: String, create: Bool) async throws -> String? {
        if path.isEmpty { return try await folderIdentifier() }
        if let id = folderIDs[path] { return id }
        guard let parent = try await folder(at: (path as NSString).deletingLastPathComponent, create: create) else {
            return nil
        }
        let name = (path as NSString).lastPathComponent
        let query = "'\(parent)' in parents and name='\(Self.quoted(name))' and mimeType='\(Self.folderType)' and trashed=false"
        let found = try await json(request(path: "drive/v3/files?fields=files(id)&q=" + Self.escape(query)))
        if let id = (found["files"] as? [[String: Any]])?.first?["id"] as? String {
            folderIDs[path] = id
            return id
        }
        guard create else { return nil }
        let body = try JSONSerialization.data(withJSONObject: ["name": name, "mimeType": Self.folderType, "parents": [parent]])
        let created = try await json(request(path: "drive/v3/files?fields=id", method: "POST", body: body,
                                             contentType: "application/json"))
        guard let id = created["id"] as? String else { throw SyncError.server("Couldn't create the Drive folder \(name).") }
        folderIDs[path] = id
        return id
    }

    /// Escapes a name for use inside '…' in a Drive search query.
    private static func quoted(_ name: String) -> String {
        name.replacingOccurrences(of: "\\", with: "\\\\").replacingOccurrences(of: "'", with: "\\'")
    }

    private static let fileFields = "id,name,modifiedTime,md5Checksum,size"

    /// Reads a Drive file resource. The MD5 checksum is the revision: it changes exactly when the content does.
    private static func remoteSave(from file: [String: Any], path: String) -> RemoteSave? {
        guard let id = file["id"] as? String,
              let modifiedText = file["modifiedTime"] as? String, let modified = parseDate(modifiedText) else { return nil }
        let size = (file["size"] as? String).flatMap { Int64($0) }
        let revision = (file["md5Checksum"] as? String).map { "md5:" + $0 } ?? "time:\(modifiedText)"
        return RemoteSave(name: path, modified: modified, id: id, revision: revision, size: size)
    }

    // MARK: Drive helpers

    private func folderIdentifier() async throws -> String {
        if let folderID { return folderID }
        let query = "name='\(Self.quoted(rootName))' and mimeType='application/vnd.google-apps.folder' and trashed=false"
        let found = try await json(request(path: "drive/v3/files?fields=files(id)&q=" + Self.escape(query)))
        if let id = (found["files"] as? [[String: Any]])?.first?["id"] as? String {
            folderID = id
            return id
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "name": rootName,
            "mimeType": "application/vnd.google-apps.folder",
        ])
        let created = try await json(request(path: "drive/v3/files?fields=id", method: "POST", body: body,
                                             contentType: "application/json"))
        guard let id = created["id"] as? String else { throw SyncError.server("Couldn't create the Drive folder.") }
        folderID = id
        return id
    }

    private func request(path: String, method: String = "GET", body: Data? = nil, contentType: String? = nil) async throws -> URLRequest {
        var request = URLRequest(url: URL(string: "https://www.googleapis.com/" + path)!)
        request.httpMethod = method
        request.httpBody = body
        if let contentType { request.setValue(contentType, forHTTPHeaderField: "Content-Type") }
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        return request
    }

    private func send(_ request: URLRequest) async throws -> Data {
        let (data, response) = try await URLSession.shared.data(for: request)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 { Self.tokenLock.withLock { Self.accessToken = nil } }
            throw SyncError.server("Google Drive error \(status).")
        }
        return data
    }

    private func json(_ request: URLRequest) async throws -> [String: Any] {
        let data = try await send(request)
        return (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
    }

    // MARK: Tokens

    /// The sign-in code from Google's answer, checking it answers this sign-in.
    static func signInCode(from callback: URL, state: String) throws -> String {
        let items = URLComponents(url: callback, resolvingAgainstBaseURL: false)?.queryItems ?? []
        guard items.first(where: { $0.name == "state" })?.value == state else {
            throw SyncError.server("The Google sign-in didn't match. Please try again.")
        }
        guard let code = items.first(where: { $0.name == "code" })?.value else {
            throw SyncError.server("Google didn't return a sign-in code.")
        }
        return code
    }

    /// A current access token. Requests that need one at the same time share a single refresh.
    private func validAccessToken() async throws -> String {
        let task: Task<String, Error> = try Self.tokenLock.withLock {
            if let accessToken = Self.accessToken, Self.accessTokenExpiry > Date().addingTimeInterval(60) {
                let token = accessToken
                return Task { token }
            }
            if let refreshing = Self.refreshing { return refreshing }
            guard let refresh = Self.refreshToken else { throw SyncError.notSignedIn }
            let task = Task { () throws -> String in
                let tokens = try await self.tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh])
                guard let token = self.store(tokens) else {
                    throw SyncError.server("Couldn't refresh the Google sign-in.")
                }
                return token
            }
            Self.refreshing = task
            return task
        }
        defer { Self.tokenLock.withLock { if Self.refreshing == task { Self.refreshing = nil } } }
        return try await task.value
    }

    @discardableResult
    private func store(_ tokens: [String: Any]) -> String? {
        let token = tokens["access_token"] as? String
        let seconds = (tokens["expires_in"] as? Double) ?? Double(tokens["expires_in"] as? Int ?? 3600)
        Self.tokenLock.withLock {
            Self.accessToken = token
            Self.accessTokenExpiry = Date().addingTimeInterval(seconds)
        }
        return token
    }

    private func tokenRequest(_ fields: [String: String]) async throws -> [String: Any] {
        var all = fields
        all["client_id"] = GoogleDriveConfig.clientID
        if fields["grant_type"] == "authorization_code" { all["redirect_uri"] = GoogleDriveConfig.redirectURI }
        var request = URLRequest(url: URL(string: "https://oauth2.googleapis.com/token")!)
        request.httpMethod = "POST"
        request.setValue("application/x-www-form-urlencoded", forHTTPHeaderField: "Content-Type")
        request.httpBody = all.map { "\($0.key)=\(Self.escape($0.value))" }.joined(separator: "&").data(using: .utf8)
        let (data, response) = try await URLSession.shared.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200,
              let object = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw SyncError.server("Google sign-in failed.")
        }
        return object
    }

    private static var refreshToken: String? {
        get {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrService as String: keychainService,
                                        kSecReturnData as String: true]
            var item: CFTypeRef?
            guard SecItemCopyMatching(query as CFDictionary, &item) == errSecSuccess, let data = item as? Data else { return nil }
            return String(data: data, encoding: .utf8)
        }
        set {
            let query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                        kSecAttrService as String: keychainService]
            SecItemDelete(query as CFDictionary)
            guard let newValue else { return }
            var add = query
            add[kSecValueData as String] = Data(newValue.utf8)
            add[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
            SecItemAdd(add as CFDictionary, nil)
        }
    }

    // MARK: Game files

    /// Uploads at least this big go in parts (Drive's resumable upload), read from disk part by part.
    static let resumableThreshold: Int64 = 5 << 20
    /// Each part; a multiple of 256 KB, as Drive requires.
    private static let partSize = 16 << 20
    private static let sessionsKey = "googleDrive.uploadSessions"

    private func send(_ request: URLRequest, upload: Data?) async throws -> (Data, HTTPURLResponse) {
        let (data, response): (Data, URLResponse)
        if let upload {
            (data, response) = try await URLSession.shared.upload(for: request, from: upload)
        } else {
            (data, response) = try await URLSession.shared.data(for: request)
        }
        guard let http = response as? HTTPURLResponse else { throw SyncError.server("Google Drive didn't answer.") }
        if http.statusCode == 401 { Self.tokenLock.withLock { Self.accessToken = nil } }
        return (data, http)
    }

    func uploadFile(_ local: URL, as path: String, replacing existing: RemoteSave?,
                    progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        let values = try local.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        let size = Int64(values.fileSize ?? 0)
        guard size >= Self.resumableThreshold else {
            let stored = try await upload(local, as: path, modified: Date(), replacing: existing)
            progress(size)
            return stored
        }
        // A session from an earlier, interrupted sync for this same file carries on where it stopped.
        let key = "\(rootName)/\(path)|\(size)|\(values.contentModificationDate?.timeIntervalSince1970 ?? 0)"
        var sessions = UserDefaults.standard.dictionary(forKey: Self.sessionsKey) as? [String: String] ?? [:]
        var offset: Int64 = 0
        var session: URL?
        if let saved = sessions[key].flatMap(URL.init(string:)), let sent = try await uploadedBytes(of: saved, size: size) {
            session = saved
            offset = sent
        }
        if session == nil {
            session = try await startUpload(of: path, size: size, replacing: existing)
            sessions[key] = session!.absoluteString
            UserDefaults.standard.set(sessions, forKey: Self.sessionsKey)
        }
        defer {
            var all = UserDefaults.standard.dictionary(forKey: Self.sessionsKey) as? [String: String] ?? [:]
            all[key] = nil
            UserDefaults.standard.set(all, forKey: Self.sessionsKey)
        }
        let handle = try FileHandle(forReadingFrom: local)
        defer { try? handle.close() }
        var failures = 0
        while true {
            progress(offset)
            let length = Int(min(Int64(Self.partSize), size - offset))
            try handle.seek(toOffset: UInt64(offset))
            let part = try autoreleasepool { try handle.read(upToCount: length) } ?? Data()
            var request = URLRequest(url: session!)
            request.httpMethod = "PUT"
            request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
            request.setValue("bytes \(offset)-\(offset + Int64(part.count) - 1)/\(size)", forHTTPHeaderField: "Content-Range")
            do {
                let (data, response) = try await send(request, upload: part)
                switch response.statusCode {
                case 200, 201:
                    progress(size)
                    let stored = (try JSONSerialization.jsonObject(with: data)) as? [String: Any] ?? [:]
                    guard let save = Self.remoteSave(from: stored, path: path) else {
                        throw SyncError.server("Google Drive didn't confirm the upload of \(path).")
                    }
                    return save
                case 308:
                    offset = Self.endOfRange(response) ?? (offset + Int64(part.count))
                    failures = 0
                    continue
                case 404, 410:
                    throw SyncError.server("Google Drive ended the upload of \(path). Sync again to start over.")
                default:
                    throw SyncError.server("Google Drive error \(response.statusCode).")
                }
            } catch let error as URLError {
                // A dropped connection: ask how much arrived and carry on, a few times.
                failures += 1
                guard failures <= 3, let sent = try await uploadedBytes(of: session!, size: size) else { throw error }
                offset = sent
            }
        }
    }

    /// Starts a resumable upload and returns its session address.
    private func startUpload(of path: String, size: Int64, replacing existing: RemoteSave?) async throws -> URL {
        var metadata: [String: Any] = ["modifiedTime": Self.formatDate(Date())]
        var request: URLRequest
        if let existing {
            request = try await self.request(path: "upload/drive/v3/files/\(existing.id)?uploadType=resumable&fields=\(Self.fileFields)",
                                             method: "PATCH", body: nil, contentType: "application/json; charset=UTF-8")
        } else {
            metadata["name"] = (path as NSString).lastPathComponent
            metadata["parents"] = [try await folder(at: (path as NSString).deletingLastPathComponent)]
            request = try await self.request(path: "upload/drive/v3/files?uploadType=resumable&fields=\(Self.fileFields)",
                                             method: "POST", body: nil, contentType: "application/json; charset=UTF-8")
        }
        request.httpBody = try JSONSerialization.data(withJSONObject: metadata)
        request.setValue("application/octet-stream", forHTTPHeaderField: "X-Upload-Content-Type")
        request.setValue("\(size)", forHTTPHeaderField: "X-Upload-Content-Length")
        let (_, response) = try await send(request, upload: nil)
        guard (200..<300).contains(response.statusCode),
              let location = response.value(forHTTPHeaderField: "Location"), let url = URL(string: location) else {
            throw SyncError.server("Google Drive error \(response.statusCode).")
        }
        return url
    }

    /// How much of a resumable upload Drive has, or nil if the session is gone (or already complete).
    private func uploadedBytes(of session: URL, size: Int64) async throws -> Int64? {
        var request = URLRequest(url: session)
        request.httpMethod = "PUT"
        request.setValue("Bearer \(try await validAccessToken())", forHTTPHeaderField: "Authorization")
        request.setValue("bytes */\(size)", forHTTPHeaderField: "Content-Range")
        guard let (_, response) = try? await send(request, upload: Data()), response.statusCode == 308 else { return nil }
        return Self.endOfRange(response) ?? 0
    }

    /// The byte after the last one Drive has, from its "Range: bytes=0-N" answer.
    private static func endOfRange(_ response: HTTPURLResponse) -> Int64? {
        guard let range = response.value(forHTTPHeaderField: "Range"),
              let last = range.split(separator: "-").last.flatMap({ Int64($0) }) else { return nil }
        return last + 1
    }

    func downloadFile(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        let request = try await request(path: "drive/v3/files/\(remote.id)?alt=media")
        let watcher = DownloadProgress(progress)
        let (temp, response) = try await URLSession.shared.download(for: request, delegate: watcher)
        defer { try? FileManager.default.removeItem(at: temp) }
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            if status == 401 { Self.tokenLock.withLock { Self.accessToken = nil } }
            throw SyncError.server("Google Drive error \(status).")
        }
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? FileManager.default.removeItem(at: local)
        try FileManager.default.moveItem(at: temp, to: local)
    }

    /// Moves the file to the Drive bin, where it can be got back for 30 days.
    func deleteFile(_ remote: RemoteSave) async throws {
        let body = try JSONSerialization.data(withJSONObject: ["trashed": true])
        _ = try await json(request(path: "drive/v3/files/\(remote.id)?fields=id", method: "PATCH", body: body,
                                   contentType: "application/json"))
    }

    // MARK: Formatting

    private static func escape(_ value: String) -> String {
        var allowed = CharacterSet.urlQueryAllowed
        allowed.remove(charactersIn: "&=+?/:'")
        return value.addingPercentEncoding(withAllowedCharacters: allowed) ?? value
    }

    private static func randomString(_ length: Int) -> String {
        let characters = Array("ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~")
        var generator = SystemRandomNumberGenerator()
        return String((0..<length).map { _ in characters.randomElement(using: &generator)! })
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private static func parseDate(_ string: String) -> Date? {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.date(from: string) ?? ISO8601DateFormatter().date(from: string)
    }

    private static func formatDate(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date)
    }
}

/// Passes a download's progress on as it arrives.
private final class DownloadProgress: NSObject, URLSessionTaskDelegate {
    private let report: (Int64) -> Void
    private var observation: NSKeyValueObservation?

    init(_ report: @escaping (Int64) -> Void) { self.report = report }

    func urlSession(_ session: URLSession, didCreateTask task: URLSessionTask) {
        observation = task.observe(\.countOfBytesReceived) { [report] task, _ in report(task.countOfBytesReceived) }
    }
}

extension GoogleDriveProvider: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
