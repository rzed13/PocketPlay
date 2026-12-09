// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import UIKit

/// A game whose save or states changed here and in the cloud: neither copy is
/// touched until the player picks one, for all of the game's records together.
struct GameConflict: Identifiable, Equatable {
    var gameID: String
    var localSavedAt: Date
    var cloudDevice: String
    var cloudSavedAt: Date
    var id: String { gameID }
}

/// Runs sync with the service chosen in Settings, and remembers how the last run went.
@MainActor
final class SaveSyncManager: ObservableObject {
    enum Service: String, CaseIterable, Identifiable {
        case off, iCloud, googleDrive
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return "Off"
            case .iCloud: return "iCloud Drive"
            case .googleDrive: return "Google Drive"
            }
        }
    }

    static let serviceKey = "saveSyncService"
    private static func lastSyncKey(_ service: Service) -> String { "saveSyncLast.\(service.rawValue)" }
    private static func lastFailureKey(_ service: Service) -> String { "saveSyncFailure.\(service.rawValue)" }
    private static func oldSavesKey(_ service: Service) -> String { "sync.oldSavesBroughtIn.\(service.rawValue)" }

    @Published var service: Service {
        didSet {
            UserDefaults.standard.set(service.rawValue, forKey: Self.serviceKey)
            loadSyncHistory()
            reloadConflicts()
            cloudGames = nil
        }
    }
    @Published private(set) var isSyncing = false
    @Published private(set) var lastMessage: String?
    /// When the selected service last synced all the way through.
    @Published private(set) var lastSync: Date?
    /// Why the selected service's most recent sync failed, if it did.
    @Published private(set) var lastFailure: String?
    @Published private(set) var iCloudAvailable = false
    @Published private(set) var googleSignedIn: Bool
    @Published private(set) var conflicts: [GameConflict] = []
    @Published private(set) var isResolving = false
    /// Getting a game's save before it starts.
    @Published private(set) var isPreparing = false
    /// This device's name in the records it sends, shown to other devices when they have to choose.
    @Published var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: Self.deviceNameKey) }
    }
    static let deviceNameKey = "sync.deviceName"

    let google = GoogleDriveProvider()
    let iCloud = ICloudDriveProvider()

    /// Games themselves are copied between this person's devices. Off until turned on.
    @Published var syncGames: Bool {
        didSet { UserDefaults.standard.set(syncGames, forKey: Self.syncGamesKey) }
    }
    /// Game files are only sent and fetched on Wi-Fi unless this is on.
    @Published var useMobileDataForGames: Bool {
        didSet { UserDefaults.standard.set(useMobileDataForGames, forKey: Self.mobileDataKey) }
    }
    static let syncGamesKey = "gameSync.enabled", mobileDataKey = "gameSync.mobileData"
    /// The game file being sent or fetched now.
    @Published private(set) var gameTransfer: GameTransferProgress?
    /// The cloud's games, live and deleted, as last read for Games in the Cloud.
    @Published private(set) var cloudGames: [RemoteRecord]?
    @Published private(set) var isChangingCloudGames = false
    private let network = NetworkWatcher()

    init() {
        let defaults = UserDefaults.standard
        service = Service(rawValue: defaults.string(forKey: Self.serviceKey) ?? "") ?? .off
        deviceName = defaults.string(forKey: Self.deviceNameKey) ?? UIDevice.current.name
        syncGames = defaults.bool(forKey: Self.syncGamesKey)
        useMobileDataForGames = defaults.bool(forKey: Self.mobileDataKey)
        googleSignedIn = google.isSignedIn
        loadSyncHistory()
        refreshAvailability()
        reloadConflicts()
    }

    private var cloud: SyncCloud? {
        switch service {
        case .off: return nil
        case .iCloud: return iCloud
        case .googleDrive: return google
        }
    }

    private let stateFiles = SyncStateFiles(folder: SyncStateFiles.defaultFolder)

    /// The account signed in to a service, as a short name for its state file.
    private func accountKey(for service: Service) -> String? {
        switch service {
        case .off: return nil
        case .iCloud: return ICloudDriveProvider.accountKey()
        case .googleDrive: return google.isSignedIn ? google.accountEmail.map { SyncStateFiles.accountKey($0.lowercased()) } : nil
        }
    }

    private func storeURL(for service: Service) -> URL? {
        accountKey(for: service).map { stateFiles.url(service: service.rawValue, account: $0) }
    }

    /// The name records are sent under: the one set in Save Sync, or the device's.
    var effectiveDeviceName: String {
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? UIDevice.current.name : name
    }

    /// Game files wait for Wi-Fi unless mobile data is allowed for them.
    var gameTransfersAllowed: Bool { useMobileDataForGames || !network.isExpensiveOrConstrained }

    private func engine(library: GameLibrary, allowGameTransfers: Bool? = nil) -> SyncEngine? {
        guard let cloud, problem(with: service) == nil, let store = storeURL(for: service) else { return nil }
        var engine = SyncEngine(cloud: cloud, library: LibrarySyncAdapter(library: library), storeURL: store,
                                backupsFolder: library.backupsFolder, deletions: library.deletions,
                                deviceName: effectiveDeviceName)
        engine.includeGames = syncGames
        engine.gameTransfersAllowed = allowGameTransfers ?? gameTransfersAllowed
        engine.progress = { [weak self] progress in
            DispatchQueue.main.async { self?.gameTransfer = progress }
        }
        return engine
    }

    // MARK: Conflicts

    private func reloadConflicts() {
        guard let url = storeURL(for: service) else { conflicts = []; return }
        let byGame = Dictionary(grouping: SyncStore.load(from: url).conflicts.values, by: { $0.key.gameID })
        conflicts = byGame.map { gameID, records in
            GameConflict(gameID: gameID,
                         localSavedAt: records.map(\.localSavedAt).max() ?? Date(),
                         cloudDevice: records.max { $0.cloudSavedAt < $1.cloudSavedAt }?.cloudDevice ?? "another device",
                         cloudSavedAt: records.map(\.cloudSavedAt).max() ?? Date())
        }.sorted { $0.gameID < $1.gameID }
    }

    func title(for conflict: GameConflict, in library: GameLibrary) -> String {
        library.game(sha1: conflict.gameID)?.title ?? "A game"
    }

    func conflict(for game: Game, in library: GameLibrary) -> GameConflict? {
        guard service != .off, let sha1 = game.sha1 else { return nil }
        return conflicts.first { $0.gameID == sha1 }
    }

    func isConflicted(_ game: Game, in library: GameLibrary) -> Bool { conflict(for: game, in: library) != nil }

    // MARK: Services

    func refreshAvailability() {
        Task.detached {
            let available = ICloudDriveProvider.containerURL() != nil
            await MainActor.run { self.iCloudAvailable = available }
        }
        googleSignedIn = google.isSignedIn
    }

    /// Why a service can't be used right now, or nil when it can.
    func problem(with service: Service) -> String? {
        switch service {
        case .off: return nil
        case .iCloud:
            return iCloudAvailable ? nil
                : "Sign in to iCloud and turn on iCloud Drive in the Settings app (your name › iCloud › iCloud Drive), then come back here."
        case .googleDrive:
            if !GoogleDriveConfig.isConfigured { return "Not configured in this build yet." }
            return googleSignedIn ? nil : "Sign in to Google to start syncing."
        }
    }

    func signInToGoogle() async {
        do {
            try await google.signIn()
            lastMessage = "Signed in to Google Drive."
        } catch {
            lastMessage = error.localizedDescription
        }
        googleSignedIn = google.isSignedIn
        google.forgetFolders()
        cloudGames = nil
        reloadConflicts()
    }

    /// Forgets the account here (what this device remembered of it stays on disk for if it signs in again).
    func signOutOfGoogle() {
        google.signOut()
        google.forgetFolders()
        googleSignedIn = false
        cloudGames = nil
        lastMessage = nil
        reloadConflicts()
    }

    // MARK: Syncing

    /// Set when a sync is asked for while one is running, so it runs once more after.
    private var syncAgain = false

    /// Syncs now. The open game's files are sent but never replaced.
    func sync(library: GameLibrary, running: RunningGame) async {
        guard service != .off, problem(with: service) == nil else { return }
        if isSyncing || isResolving || isPreparing {
            syncAgain = true
            while isSyncing || isResolving || isPreparing { try? await Task.sleep(nanoseconds: 200_000_000) }
            guard syncAgain else { return }
        }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            syncAgain = false
            await runOnce(library: library, running: running)
        } while syncAgain
    }

    private func runOnce(library: GameLibrary, running: RunningGame) async {
        if service == .googleDrive && google.accountEmail == nil { await google.fetchAccountEmail() }
        // Put the open game's latest in-game save on disk so it can be sent.
        await running.flushSave()
        library.refreshFilesFolder()
        await bringInOldSavesOnce(library: library)
        guard let engine = engine(library: library) else {
            lastMessage = "Sync failed: couldn't tell which account is signed in. Try again in a moment."
            lastFailure = lastMessage
            return
        }
        do {
            let report = try await engine.run()
            lastMessage = report.summary
            lastSync = Date()
            lastFailure = nil
            UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey(service))
            UserDefaults.standard.removeObject(forKey: Self.lastFailureKey(service))
        } catch {
            lastMessage = "Sync failed: \(error.localizedDescription)"
            lastFailure = error.localizedDescription
            UserDefaults.standard.set(lastFailure, forKey: Self.lastFailureKey(service))
        }
        gameTransfer = nil
        reloadConflicts()
        library.refreshFilesFolder()
        if service == .iCloud { iCloud.releaseLargeFiles() }
    }

    /// Before a game starts: brings in its save and states if the cloud has
    /// newer ones, so a game never starts on an old or blank save that then gets
    /// sent. With no network at all it starts straight away (sync catches up
    /// later); with a network but no answer from the cloud, the player is asked.
    func prepare(_ game: Game, library: GameLibrary) async -> StartCheck.Outcome {
        guard service != .off, problem(with: service) == nil, let sha1 = game.sha1,
              let engine = engine(library: library) else { return .ready }
        if network.isOffline { return .offline }
        isPreparing = true
        defer { isPreparing = false }
        // A sync already running brings it in anyway.
        var waited = 0
        while isSyncing || isResolving {
            try? await Task.sleep(nanoseconds: 200_000_000)
            waited += 1
            if waited > 50 { return .warning("Sync is still running. Play the copy on this iPhone?") }
        }
        let outcome = await StartCheck.run(offline: network.isOffline) { try await engine.run(only: [sha1]) }
        reloadConflicts()
        library.refreshFilesFolder()
        return outcome
    }

    /// Keeps one copy of everything for a conflicted game: this device's, or
    /// the cloud's. The other goes to History in the cloud or Sync Backups here.
    func resolve(_ conflict: GameConflict, keeping choice: SyncEngine.Choice,
                 library: GameLibrary, running: RunningGame) async {
        guard let engine = engine(library: library), !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        while isSyncing || isPreparing { try? await Task.sleep(nanoseconds: 200_000_000) }
        if let current = running.current, current.game.sha1 == conflict.gameID {
            await withCheckedContinuation { continuation in running.end { continuation.resume() } }
        }
        let title = title(for: conflict, in: library)
        do {
            _ = try await engine.resolve(game: conflict.gameID, keeping: choice)
            lastMessage = choice == .keepLocal
                ? "Kept this iPhone's copy of \(title). The \(conflict.cloudDevice) copy stays in the cloud's history."
                : "Kept the \(conflict.cloudDevice) copy of \(title). This iPhone's copy is in Sync Backups."
        } catch {
            lastMessage = "Couldn't settle \(title): \(error.localizedDescription)"
        }
        reloadConflicts()
        library.refreshFilesFolder()
    }

    // MARK: Games in the cloud

    func refreshCloudGames(library: GameLibrary) async {
        guard let engine = engine(library: library) else { cloudGames = nil; return }
        do {
            cloudGames = try await engine.cloudGames()
        } catch {
            lastMessage = "Couldn't read the games in the cloud: \(error.localizedDescription)"
        }
    }

    /// Fetches one game now, on mobile data too (the player asked).
    func download(_ record: RemoteRecord, library: GameLibrary) async {
        guard var engine = engine(library: library, allowGameTransfers: true), !isChangingCloudGames, !isSyncing else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false; gameTransfer = nil }
        engine.includeGames = true
        do {
            let report = try await engine.run(only: [record.key.identifier])
            lastMessage = report.summary
        } catch {
            lastMessage = "Couldn't download \(record.metadata["title"] ?? "the game"): \(error.localizedDescription)"
        }
        library.refreshFilesFolder()
    }

    /// Brings back a game deleted in the last 30 days, with its save and states.
    func restore(_ record: RemoteRecord, library: GameLibrary, running: RunningGame) async {
        guard let engine = engine(library: library), !isChangingCloudGames else { return }
        isChangingCloudGames = true
        do {
            try await engine.restore(game: record.key.identifier)
            lastMessage = "Restored \(record.metadata["title"] ?? "the game")."
        } catch {
            lastMessage = "Couldn't restore it: \(error.localizedDescription)"
        }
        isChangingCloudGames = false
        await refreshCloudGames(library: library)
        await sync(library: library, running: running)
    }

    // MARK: Saves from earlier versions

    /// Once per service: saves kept by earlier versions of the app (one cloud
    /// folder per game) fill in games here that have no save. Nothing is replaced.
    private func bringInOldSavesOnce(library: GameLibrary) async {
        let key = Self.oldSavesKey(service)
        guard !UserDefaults.standard.bool(forKey: key) else { return }
        if (try? await bringInOldSaves(library: library, replaceNone: true)) != nil {
            UserDefaults.standard.set(true, forKey: key)
        }
    }

    /// Reads the folder earlier versions synced saves to and imports each game's
    /// save and states (matched by name). With `replaceNone`, only games without a
    /// save take one; otherwise a different save waits for the player's choice.
    @discardableResult
    func bringInOldSaves(library: GameLibrary, replaceNone: Bool) async throws -> Int {
        let old: SyncCloud
        switch service {
        case .off: return 0
        case .iCloud: old = ICloudDriveProvider(subfolder: "Saves")
        case .googleDrive: old = GoogleDriveProvider(rootName: GoogleDriveConfig.oldSavesFolderName)
        }
        let files = try await old.listAll()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("PocketPlay Old Saves \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var count = 0
        let byFolder = Dictionary(grouping: files.filter { $0.name.contains("/") }, by: { String($0.name.split(separator: "/")[0]) })
        for (folder, entries) in byFolder {
            guard let save = entries.first(where: { $0.name == "\(folder)/\(folder).sav" }) else { continue }
            let local = scratch.appendingPathComponent(save.name)
            guard let game = library.matchingGame(for: local) else { continue }
            if replaceNone, FileManager.default.fileExists(atPath: library.saveURL(for: game).path),
               !FileHash.isBlank(library.saveURL(for: game)) { continue }
            for entry in entries where entry.name.hasSuffix(".sav") || entry.name.contains("/States/") {
                try await old.get(entry, to: scratch.appendingPathComponent(entry.name)) { _ in }
            }
            try library.importSave(local, into: game, move: false)
            count += 1
        }
        library.refreshFilesFolder()
        return count
    }

    private func loadSyncHistory() {
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey(service)) as? Date
        lastFailure = UserDefaults.standard.string(forKey: Self.lastFailureKey(service))
    }
}

/// The library, for sync running off the main thread.
final class LibrarySyncAdapter: SyncLibrary, @unchecked Sendable {
    let library: GameLibrary

    init(library: GameLibrary) { self.library = library }

    func games() async -> [SyncGame] { await MainActor.run { library.syncGames() } }

    func isOpen(_ sha1: String) -> Bool { OpenGames.shared.contains(sha1) }

    func addGame(sha1: String, from file: URL, metadata: [String: String]) async throws {
        try await MainActor.run { try library.addSyncedGame(sha1: sha1, from: file, metadata: metadata) }
    }

    func updateGame(sha1: String, metadata: [String: String]) async {
        await MainActor.run { library.updateSyncedGame(sha1: sha1, metadata: metadata) }
    }

    func removeGame(sha1: String) async {
        await MainActor.run {
            if let game = library.game(sha1: sha1) { library.remove(game) }
        }
    }
}

/// Whether the connection is one game files shouldn't use without asking:
/// mobile data or a personal hotspot (expensive), or Low Data Mode (constrained).
final class NetworkWatcher {
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensiveOrConstrained = false
    private var unsatisfied = false
    private var known = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock {
                self.expensiveOrConstrained = path.isExpensive || path.isConstrained
                self.unsatisfied = path.status == .unsatisfied
                self.known = true
            }
        }
        monitor.start(queue: DispatchQueue(label: "PocketPlay.NetworkWatcher"))
    }

    deinit { monitor.cancel() }

    /// Until the first answer comes in, assumed to be.
    var isExpensiveOrConstrained: Bool { lock.withLock { !known || expensiveOrConstrained } }

    /// No network at all (Airplane Mode, no Wi-Fi or mobile data). Unknown counts as online.
    var isOffline: Bool { lock.withLock { known && unsatisfied } }
}

/// What happens before a game starts with sync on.
enum StartCheck {
    enum Outcome: Equatable {
        /// Checked (and fetched if newer): play.
        case ready
        /// No network: play this device's save; it's sent when there's a connection.
        case offline
        /// A network, but the cloud failed or didn't answer: ask before playing.
        case warning(String)
    }

    /// How long the cloud gets to answer before the player is asked.
    static let timeout: Double = 5

    /// Runs the check, giving up after `timeout` seconds without waiting for it to stop.
    static func run(offline: Bool, timeout: Double = timeout,
                    _ check: @escaping () async throws -> SyncReport) async -> Outcome {
        if offline { return .offline }
        let result: Result<SyncReport, Error>? = await withCheckedContinuation { continuation in
            let gate = OnceGate()
            Task {
                let result: Result<SyncReport, Error>
                do { result = .success(try await check()) } catch { result = .failure(error) }
                if gate.open() { continuation.resume(returning: result) }
            }
            Task {
                try? await Task.sleep(nanoseconds: UInt64(timeout * 1_000_000_000))
                if gate.open() { continuation.resume(returning: nil) }
            }
        }
        switch result {
        case .some(.success(let report)):
            if let failure = report.failed.first {
                return .warning("Couldn't get the cloud's save: \(failure.1). Play the copy on this iPhone?")
            }
            return .ready
        case .some(.failure(let error)):
            return .warning("Couldn't check the cloud for a newer save (\(error.localizedDescription)). Play the copy on this iPhone?")
        case .none:
            return .warning("The cloud didn't answer in time. Play the copy on this iPhone?")
        }
    }
}

/// Lets exactly one of several racers through.
private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    func open() -> Bool { lock.withLock { defer { opened = true }; return !opened } }
}
