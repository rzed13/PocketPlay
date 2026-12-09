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
    /// Access only to files this app creates (its "PocketPlay Saves" folder).
    static let scope = "https://www.googleapis.com/auth/drive.file"
    static let folderName = "PocketPlay Saves"

    static var isConfigured: Bool { !clientID.isEmpty }
    /// Google's iOS clients use the reversed client ID as the redirect scheme.
    static var redirectScheme: String {
        clientID.components(separatedBy: ".").reversed().joined(separator: ".")
    }
    static var redirectURI: String { "\(redirectScheme):/oauth2redirect" }
}

/// Saves in a "PocketPlay Saves" folder in the user's Google Drive, using
/// Google's OAuth sign-in (with PKCE) and the Drive REST API directly.
final class GoogleDriveProvider: NSObject, SaveSyncProvider {
    let displayName = "Google Drive"

    private static let keychainService = "PocketPlay.GoogleDrive"
    private static let emailKey = "googleDriveEmail"

    // The access token and any refresh under way, under `tokenLock`: several
    // sync requests can ask for a token at once.
    private let tokenLock = NSLock()
    private var accessToken: String?
    private var accessTokenExpiry = Date.distantPast
    private var refreshing: Task<String, Error>?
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
        tokenLock.withLock {
            accessToken = nil
            refreshing = nil
        }
        folderID = nil
        folderIDs = [:]
        UserDefaults.standard.removeObject(forKey: Self.emailKey)
    }

    // MARK: SaveSyncProvider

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

    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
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

    func download(_ remote: RemoteSave, to local: URL) async throws {
        let data = try await send(request(path: "drive/v3/files/\(remote.id)?alt=media"))
        try FileManager.default.createDirectory(at: local.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: local, options: .atomic)
    }

    // MARK: Drive helpers

    private func folderIdentifier() async throws -> String {
        if let folderID { return folderID }
        let query = "name='\(GoogleDriveConfig.folderName)' and mimeType='application/vnd.google-apps.folder' and trashed=false"
        let found = try await json(request(path: "drive/v3/files?fields=files(id)&q=" + Self.escape(query)))
        if let id = (found["files"] as? [[String: Any]])?.first?["id"] as? String {
            folderID = id
            return id
        }
        let body = try JSONSerialization.data(withJSONObject: [
            "name": GoogleDriveConfig.folderName,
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
            if status == 401 { tokenLock.withLock { accessToken = nil } }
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
        let task: Task<String, Error> = try tokenLock.withLock {
            if let accessToken, accessTokenExpiry > Date().addingTimeInterval(60) {
                let token = accessToken
                return Task { token }
            }
            if let refreshing { return refreshing }
            guard let refresh = Self.refreshToken else { throw SyncError.notSignedIn }
            let task = Task { () throws -> String in
                let tokens = try await self.tokenRequest(["grant_type": "refresh_token", "refresh_token": refresh])
                guard let token = self.store(tokens) else {
                    throw SyncError.server("Couldn't refresh the Google sign-in.")
                }
                return token
            }
            refreshing = task
            return task
        }
        defer { tokenLock.withLock { if refreshing == task { refreshing = nil } } }
        return try await task.value
    }

    @discardableResult
    private func store(_ tokens: [String: Any]) -> String? {
        let token = tokens["access_token"] as? String
        let seconds = (tokens["expires_in"] as? Double) ?? Double(tokens["expires_in"] as? Int ?? 3600)
        tokenLock.withLock {
            accessToken = token
            accessTokenExpiry = Date().addingTimeInterval(seconds)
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

extension GoogleDriveProvider: ASWebAuthenticationPresentationContextProviding {
    func presentationAnchor(for session: ASWebAuthenticationSession) -> ASPresentationAnchor {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        return scenes.flatMap(\.windows).first { $0.isKeyWindow } ?? ASPresentationAnchor()
    }
}
