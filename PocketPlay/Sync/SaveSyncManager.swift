// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import Network
import UIKit

/// Runs save sync with the service chosen in Settings, and remembers how the
/// last run went.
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
    /// Before syncs were tracked per service there was one date for all.
    private static let legacyLastSyncKey = "saveSyncLast"
    private static func lastSyncKey(_ service: Service) -> String { "saveSyncLast.\(service.rawValue)" }
    private static func lastFailureKey(_ service: Service) -> String { "saveSyncFailure.\(service.rawValue)" }

    @Published var service: Service {
        didSet {
            UserDefaults.standard.set(service.rawValue, forKey: Self.serviceKey)
            conflicts = savedConflicts()
            loadSyncHistory()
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
    /// Games changed on this iPhone and in the cloud since they last matched.
    /// Neither copy is touched until the player picks one in Save Sync.
    @Published private(set) var conflicts: [RecordConflict] = []
    @Published private(set) var isResolving = false
    /// This device's name in the records it sends, shown to other devices when they have to choose.
    @Published var deviceName: String {
        didSet { UserDefaults.standard.set(deviceName, forKey: Self.deviceNameKey) }
    }
    static let deviceNameKey = "sync.deviceName"

    let google = GoogleDriveProvider()
    let iCloud = ICloudDriveProvider()
    /// Game files, in a folder of their own beside the saves.
    let googleGames = GoogleDriveProvider(rootName: GoogleDriveConfig.gamesFolderName)
    let iCloudGames = ICloudDriveProvider(subfolder: "Games")

    /// Games are copied between this person's devices along with their saves. Off until turned on.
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
    /// The cloud's list of games, as last read for Games in the Cloud.
    @Published private(set) var cloudGames: CloudGameIndex?
    @Published private(set) var isChangingCloudGames = false
    private let network = NetworkWatcher()

    init() {
        let defaults = UserDefaults.standard
        let chosen = Service(rawValue: defaults.string(forKey: Self.serviceKey) ?? "") ?? .off
        if let legacy = defaults.object(forKey: Self.legacyLastSyncKey) as? Date {
            if chosen != .off { defaults.set(legacy, forKey: Self.lastSyncKey(chosen)) }
            defaults.removeObject(forKey: Self.legacyLastSyncKey)
        }
        service = chosen
        deviceName = defaults.string(forKey: Self.deviceNameKey) ?? UIDevice.current.name
        syncGames = defaults.bool(forKey: Self.syncGamesKey)
        useMobileDataForGames = defaults.bool(forKey: Self.mobileDataKey)
        googleSignedIn = google.isSignedIn
        adoptOldStateFiles()
        loadSyncHistory()
        refreshAvailability()
        conflicts = savedConflicts()
    }

    private var provider: SaveSyncProvider? {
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

    /// Where the engine keeps what the service's signed-in account last agreed
    /// with this device; nil when no account is known.
    private func stateURL(for service: Service, version: Int = 3) -> URL? {
        guard let account = accountKey(for: service) else { return nil }
        return stateFiles.url(service: service.rawValue, account: account, version: version)
    }

    private static func adoptedKey(_ service: Service) -> String { "saveSyncStatePerAccount.\(service.rawValue)" }

    /// Once: state files from before they were kept per account go to the
    /// account signed in now. If none is, they're left unused, as nobody can
    /// tell whose they were.
    private func adoptOldStateFiles() {
        let defaults = UserDefaults.standard
        for service in [Service.iCloud, .googleDrive] where !defaults.bool(forKey: Self.adoptedKey(service)) {
            if let account = accountKey(for: service) {
                stateFiles.adoptUnkeyedFiles(service: service.rawValue, account: account)
                defaults.set(true, forKey: Self.adoptedKey(service))
            } else if service == .iCloud || !google.isSignedIn {
                defaults.set(true, forKey: Self.adoptedKey(service))
            }
            // Signed in to Google but the address isn't known yet: decided once it is.
        }
    }

    private func savedConflicts() -> [RecordConflict] {
        guard let url = stateURL(for: service) else { return [] }
        return SyncState.load(from: url).conflicts.values.sorted { $0.game < $1.game }
    }

    /// The name records are sent under: the one set in Save Sync, or the device's.
    var effectiveDeviceName: String {
        let name = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        return name.isEmpty ? UIDevice.current.name : name
    }

    private func engine(library: GameLibrary) -> SaveSyncEngine? {
        guard let provider, let state = stateURL(for: service) else { return nil }
        var engine = SaveSyncEngine(catalog: LibraryCatalog(library: library),
                                    backupsFolder: library.savesFolder.appendingPathComponent("Sync Backups", isDirectory: true),
                                    stateURL: state, provider: provider,
                                    deviceName: effectiveDeviceName)
        engine.legacyStateURL = stateURL(for: service, version: 2)
        return engine
    }

    private func game(named folder: String, in library: GameLibrary) -> Game? {
        library.games.first { LibraryCatalog.gameFolder(forSave: library.saveURL(for: $0)) == folder }
    }

    /// The game's name, for showing a conflict.
    func title(for conflict: RecordConflict, in library: GameLibrary) -> String {
        game(named: conflict.game, in: library)?.title ?? conflict.game
    }

    /// The game's conflict, if its saves are waiting for the player to pick a copy.
    func conflict(for game: Game, in library: GameLibrary) -> RecordConflict? {
        guard service != .off, !conflicts.isEmpty else { return nil }
        let folder = LibraryCatalog.gameFolder(forSave: library.saveURL(for: game))
        return conflicts.first { $0.game == folder }
    }

    func isConflicted(_ game: Game, in library: GameLibrary) -> Bool {
        conflict(for: game, in: library) != nil
    }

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
        googleGames.forgetFolders()
        cloudGames = nil
        adoptOldStateFiles()
        conflicts = savedConflicts()
    }

    /// Forgets the account here, including what this device remembered of it
    /// (that stays on disk for if it signs in again).
    func signOutOfGoogle() {
        google.signOut()
        googleGames.forgetFolders()
        googleSignedIn = false
        conflicts = savedConflicts()
        cloudGames = nil
        lastMessage = nil
    }

    /// Set when a sync is asked for while one is running, so it runs once more after.
    private var syncAgain = false

    /// Syncs now. The open game's files are sent but never replaced (the
    /// emulator has its save open), and a game whose save arrives from
    /// elsewhere loses its resume point, so it starts from the newer save.
    func sync(library: GameLibrary, running: RunningGame) async {
        guard problem(with: service) == nil, provider != nil else { return }
        if isSyncing || isResolving {
            // One is already running: make it go round once more, and return
            // when it's done (a background task waits on this).
            syncAgain = true
            while isSyncing || isResolving { try? await Task.sleep(nanoseconds: 200_000_000) }
            // Settling a conflict doesn't re-run sync, so do it here if still wanted.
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
        if service == .googleDrive && google.accountEmail == nil {
            // Signed in, but which account wasn't found out then.
            await google.fetchAccountEmail()
            adoptOldStateFiles()
        }
        guard let engine = engine(library: library) else {
            if provider != nil {
                lastMessage = "Sync failed: couldn't tell which account is signed in. Try again in a moment."
                lastFailure = lastMessage
            }
            return
        }
        // Put the open game's latest in-game save on disk so it can be sent.
        await running.flushSave()
        do {
            let report = try await engine.run()
            conflicts = engine.conflicts()
            lastMessage = report.summary
            if !report.skipped.isEmpty {
                let games = report.skipped.sorted().map { game(named: $0, in: library)?.title ?? $0 }
                lastMessage = (lastMessage ?? "") + " Waiting on \(games.joined(separator: ", ")): the cloud has newer saves, but the game is open. Close it (✕ on the Resume bar) to bring them in."
            }
            lastSync = Date()
            lastFailure = nil
            UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey(service))
            UserDefaults.standard.removeObject(forKey: Self.lastFailureKey(service))
        } catch {
            lastMessage = "Sync failed: \(error.localizedDescription)"
            lastFailure = error.localizedDescription
            UserDefaults.standard.set(lastFailure, forKey: Self.lastFailureKey(service))
            return
        }
        // Then the games themselves.
        guard syncGames, let games = gameEngine(library: library) else { return }
        do {
            let report = try await games.run()
            gameTransfer = nil
            if let summary = report.summary { lastMessage = [lastMessage, summary].compactMap { $0 }.joined(separator: " ") }
            if !report.downloaded.isEmpty {
                // Games just added bring their saves in now rather than next time.
                _ = try? await engine.run()
                conflicts = engine.conflicts()
            }
            if service == .iCloud { iCloudGames.releaseSentFiles() }
        } catch {
            gameTransfer = nil
            lastMessage = [lastMessage, "Games didn't sync: \(error.localizedDescription)"].compactMap { $0 }.joined(separator: " ")
        }
    }

    // MARK: Games

    private var gameProvider: GameFileProvider? {
        switch service {
        case .off: return nil
        case .iCloud: return iCloudGames
        case .googleDrive: return googleGames
        }
    }

    /// Game files wait for Wi-Fi unless mobile data is allowed for them.
    var gameTransfersAllowed: Bool { useMobileDataForGames || !network.isExpensiveOrConstrained }

    private func gameEngine(library: GameLibrary) -> GameSyncEngine? {
        guard let provider = gameProvider, problem(with: service) == nil else { return nil }
        var engine = GameSyncEngine(catalog: LibraryGameCatalog(library: library), provider: provider,
                                    deviceName: effectiveDeviceName)
        engine.transfersAllowed = gameTransfersAllowed
        engine.skipList = library.skipList.entries
        engine.progress = { [weak self] progress in
            DispatchQueue.main.async { self?.gameTransfer = progress }
        }
        return engine
    }

    /// Reads the cloud's list of games for Games in the Cloud.
    func refreshCloudGames(library: GameLibrary) async {
        guard let engine = gameEngine(library: library) else { cloudGames = nil; return }
        do {
            cloudGames = try await engine.cloudIndex()
        } catch {
            lastMessage = "Couldn't read the games in the cloud: \(error.localizedDescription)"
        }
    }

    /// Fetches a game the player asked for, even one deleted here before.
    func download(_ game: CloudGame, library: GameLibrary) async {
        guard let engine = gameEngine(library: library), !isChangingCloudGames, !isSyncing else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false; gameTransfer = nil }
        library.skipList.remove(game)
        do {
            let report = try await engine.download(game.romChecksum)
            lastMessage = report.summary
        } catch {
            lastMessage = "Couldn't download \(game.title): \(error.localizedDescription)"
        }
    }

    /// Takes a game out of the cloud (to the service's bin). Devices that have it keep it.
    func removeFromCloud(_ game: CloudGame, library: GameLibrary) async {
        guard let engine = gameEngine(library: library), !isChangingCloudGames, !isSyncing else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false }
        do {
            try await engine.remove(game.romChecksum)
            lastMessage = "Removed \(game.title) from the cloud."
        } catch {
            lastMessage = "Couldn't remove \(game.title): \(error.localizedDescription)"
        }
        await refreshCloudGames(library: library)
    }

    /// Lets a game removed from the cloud be sent again by the next sync.
    func sendAgain(_ game: CloudGame, library: GameLibrary) async {
        guard let engine = gameEngine(library: library), !isChangingCloudGames else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false }
        do {
            try await engine.allowAgain(game.romChecksum)
        } catch {
            lastMessage = "Couldn't change \(game.title): \(error.localizedDescription)"
        }
        await refreshCloudGames(library: library)
    }

    private func loadSyncHistory() {
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey(service)) as? Date
        lastFailure = UserDefaults.standard.string(forKey: Self.lastFailureKey(service))
    }

    /// Settles a conflicted game by keeping one device's save, resume point and
    /// states together; the other copy is kept in Sync Backups. If the game is
    /// open it's closed first, so it can't write over what's kept.
    func resolve(_ conflict: RecordConflict, keeping choice: SaveSyncEngine.Choice,
                 library: GameLibrary, running: RunningGame) async {
        guard let engine = engine(library: library), !isResolving else { return }
        isResolving = true
        defer { isResolving = false }
        while isSyncing { try? await Task.sleep(nanoseconds: 200_000_000) }

        if let current = running.current,
           LibraryCatalog.gameFolder(forSave: library.saveURL(for: current.game)) == conflict.game {
            await withCheckedContinuation { continuation in running.end { continuation.resume() } }
        }
        let title = title(for: conflict, in: library)
        do {
            try await engine.resolve(conflict.game, keeping: choice)
            lastMessage = choice == .keepLocal
                ? "Kept this iPhone's saves for \(title). The \(conflict.cloudDevice) copy is in Sync Backups."
                : "Kept the \(conflict.cloudDevice) saves for \(title). This iPhone's copy is in Sync Backups."
        } catch {
            lastMessage = "Couldn't settle \(title): \(error.localizedDescription)"
        }
        conflicts = engine.conflicts()
    }
}

/// Whether the connection is one game files shouldn't use without asking:
/// mobile data or a personal hotspot (expensive), or Low Data Mode (constrained).
final class NetworkWatcher {
    private let monitor = NWPathMonitor()
    private let lock = NSLock()
    private var expensiveOrConstrained = false
    private var known = false

    init() {
        monitor.pathUpdateHandler = { [weak self] path in
            guard let self else { return }
            self.lock.withLock {
                self.expensiveOrConstrained = path.isExpensive || path.isConstrained
                self.known = true
            }
        }
        monitor.start(queue: DispatchQueue(label: "PocketPlay.NetworkWatcher"))
    }

    deinit { monitor.cancel() }

    /// Until the first answer comes in, assumed to be.
    var isExpensiveOrConstrained: Bool { lock.withLock { !known || expensiveOrConstrained } }
}
