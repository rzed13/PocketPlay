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
        #if DEBUG
        /// A folder on the Mac that several simulators share (debug builds only).
        case sharedFolder
        #endif
        var id: String { rawValue }
        var title: String {
            switch self {
            case .off: return "Off"
            case .iCloud: return "iCloud Drive"
            case .googleDrive: return "Google Drive"
            #if DEBUG
            case .sharedFolder: return "Shared Folder (Test)"
            #endif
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
    #if DEBUG
    let sharedFolder = SharedFolderCloud()
    #endif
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
    /// Saves and save states deleted in the last 30 days, for Games in the Cloud › Recently Deleted.
    @Published private(set) var deletedSaves: [RemoteRecord] = []
    /// Until the first sync here has fetched everything: records done, and to do.
    @Published private(set) var setupProgress: (done: Int, total: Int)?
    /// The first sync with this service and account has fetched everything.
    @Published private(set) var isSetUp = true
    private let network = NetworkWatcher()
    /// This device, to the cloud's Devices/ folder and change marker.
    static let deviceIDKey = "sync.deviceID"
    private static func fullSyncKey(_ service: Service) -> String { "sync.lastFull.\(service.rawValue)" }
    let deviceID: String = {
        if let id = UserDefaults.standard.string(forKey: SaveSyncManager.deviceIDKey) { return id }
        let id = UUID().uuidString
        UserDefaults.standard.set(id, forKey: SaveSyncManager.deviceIDKey)
        return id
    }()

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
        #if DEBUG
        case .sharedFolder: return sharedFolder
        #endif
        }
    }

    private let stateFiles = SyncStateFiles(folder: SyncStateFiles.defaultFolder)

    /// The account signed in to a service, as a short name for its state file.
    private func accountKey(for service: Service) -> String? {
        switch service {
        case .off: return nil
        case .iCloud: return ICloudDriveProvider.accountKey()
        case .googleDrive: return google.isSignedIn ? google.accountEmail.map { SyncStateFiles.accountKey($0.lowercased()) } : nil
        #if DEBUG
        case .sharedFolder: return "shared-folder"
        #endif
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
        engine.uploadROMs = syncGames
        engine.deviceID = deviceID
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
        #if DEBUG
        case .sharedFolder:
            return SharedFolderCloud.folderPath == nil ? "Launch with -sync.sharedFolderPath <folder>." : nil
        #endif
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
        guard var engine = engine(library: library) else {
            lastMessage = "Sync failed: couldn't tell which account is signed in. Try again in a moment."
            lastFailure = lastMessage
            return
        }
        isSetUp = engine.isSetUp()
        if !isSetUp {
            engine.recordProgress = { [weak self] done, total in
                DispatchQueue.main.async { self?.setupProgress = (done, total) }
            }
        }
        defer { setupProgress = nil }
        // A full look once a day (it also clears out what expired); otherwise only
        // when another device changed something or something changed here.
        let lastFull = UserDefaults.standard.object(forKey: Self.fullSyncKey(service)) as? Date ?? .distantPast
        let full = Date().timeIntervalSince(lastFull) > 24 * 3600
        if !full, !(await engine.needsSync()) {
            lastMessage = "Everything is up to date."
            lastSync = Date()
            lastFailure = nil
            UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey(service))
            UserDefaults.standard.removeObject(forKey: Self.lastFailureKey(service))
            return
        }
        do {
            let report = try await engine.run(full: full)
            if full { UserDefaults.standard.set(Date(), forKey: Self.fullSyncKey(service)) }
            isSetUp = engine.isSetUp()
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
        // After the first sync: saves from 0.2.x's cloud folder fill in games that
        // still have none here or in the cloud (sent by the next sync).
        if await bringInOldSavesOnce(library: library) > 0 { syncAgain = true }
        if service == .iCloud { iCloud.releaseLargeFiles() }
    }

    /// Whether a game started now should wait for the sync running in the
    /// background (opening the app, coming back to it) to bring its save up to
    /// date. Not offline: then it starts straight away.
    var shouldWaitForSync: Bool { isSyncing && !network.isOffline }

    /// Waits for the running sync to finish.
    func waitForBackgroundSync() async {
        while isSyncing { try? await Task.sleep(nanoseconds: 100_000_000) }
    }

    /// Whether a game has to wait for its save before it starts: only when sync
    /// is on and this device has no save for it at all (or a blank one), so a
    /// game never starts from nothing over progress made elsewhere. Anything
    /// else starts at once; background syncs keep saves current, and a save
    /// changed on two devices becomes the usual choice.
    func needsSaveFirst(_ game: Game, library: GameLibrary) -> Bool {
        guard service != .off, problem(with: service) == nil, game.sha1 != nil else { return false }
        let save = library.saveURL(for: game)
        let size = (try? save.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0
        return size == 0 || FileHash.isBlank(save)
    }

    /// Fetches the save of a game with none here (see `needsSaveFirst`). With no
    /// network it starts straight away; if the cloud fails or is slow, the
    /// player is asked.
    func prepare(_ game: Game, library: GameLibrary) async -> StartCheck.Outcome {
        guard let sha1 = game.sha1, let engine = engine(library: library) else { return .ready }
        if network.isOffline { return .offline }
        isPreparing = true
        defer { isPreparing = false }
        let outcome = await StartCheck.run(offline: network.isOffline) { try await engine.fetchNewer(game: sha1) }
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
            deletedSaves = try await engine.deletedSavesAndStates()
        } catch {
            lastMessage = "Couldn't read the games in the cloud: \(error.localizedDescription)"
        }
    }

    /// Fetches every game in the cloud that isn't on this device, whether or not
    /// Sync Games is on. On mobile data only if the player said so.
    func downloadAll(_ records: [RemoteRecord], useMobileData: Bool, library: GameLibrary) async {
        let allowed = useMobileData || gameTransfersAllowed
        await waitForSync()
        guard var engine = engine(library: library, allowGameTransfers: allowed), !isChangingCloudGames, !isSyncing,
              !records.isEmpty else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false; gameTransfer = nil; setupProgress = nil }
        engine.downloadROMs = true
        engine.recordProgress = { [weak self] done, total in
            DispatchQueue.main.async { self?.setupProgress = (done, total) }
        }
        do {
            let report = try await engine.run(only: Set(records.map(\.key.identifier)))
            lastMessage = report.summary
        } catch {
            lastMessage = "Couldn't download the games: \(error.localizedDescription)"
        }
        library.refreshFilesFolder()
    }

    /// A sync already running (the one started on opening the app, say) finishes
    /// first, so a download the player asked for isn't dropped.
    private func waitForSync() async {
        for _ in 0..<600 where isSyncing || isChangingCloudGames {
            try? await Task.sleep(nanoseconds: 100_000_000)
        }
    }

    /// Whether game files would go over mobile data now.
    var onMobileData: Bool { network.isExpensiveOrConstrained }

    /// Fetches one game now, on mobile data too (the player asked).
    func download(_ record: RemoteRecord, library: GameLibrary) async {
        await waitForSync()
        guard var engine = engine(library: library, allowGameTransfers: true), !isChangingCloudGames, !isSyncing else { return }
        isChangingCloudGames = true
        defer { isChangingCloudGames = false; gameTransfer = nil }
        engine.downloadROMs = true
        do {
            let report = try await engine.run(only: [record.key.identifier])
            lastMessage = report.summary
        } catch {
            lastMessage = "Couldn't download \(record.metadata["title"] ?? "the game"): \(error.localizedDescription)"
        }
        library.refreshFilesFolder()
    }

    /// Brings back a save, or all save states, deleted in the last 30 days.
    func restore(_ kind: RecordKind, of gameID: String, library: GameLibrary, running: RunningGame) async {
        guard let engine = engine(library: library), !isChangingCloudGames else { return }
        isChangingCloudGames = true
        do {
            try await engine.restore(game: gameID, kinds: [kind])
            lastMessage = kind == .save ? "Restored the save." : "Restored the save states."
        } catch {
            lastMessage = "Couldn't restore it: \(error.localizedDescription)"
        }
        isChangingCloudGames = false
        await refreshCloudGames(library: library)
        await sync(library: library, running: running)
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
    private func bringInOldSavesOnce(library: GameLibrary) async -> Int {
        let key = Self.oldSavesKey(service)
        guard !UserDefaults.standard.bool(forKey: key), let url = storeURL(for: service),
              SyncStore.load(from: url).setUp else { return 0 }
        guard let count = try? await bringInOldSaves(library: library) else { return 0 }
        UserDefaults.standard.set(true, forKey: key)
        return count
    }

    /// Reads the folder earlier versions synced saves to and imports each game's
    /// save and states (matched by name), for games with no save here, in the
    /// cloud or deleted. Blank saves are skipped. Nothing is replaced.
    @discardableResult
    func bringInOldSaves(library: GameLibrary) async throws -> Int {
        let old: SyncCloud
        switch service {
        case .off: return 0
        case .iCloud: old = ICloudDriveProvider(subfolder: "Saves")
        case .googleDrive: old = GoogleDriveProvider(rootName: GoogleDriveConfig.oldSavesFolderName)
        #if DEBUG
        case .sharedFolder: return 0
        #endif
        }
        let files = try await old.listAll()
        let scratch = FileManager.default.temporaryDirectory.appendingPathComponent("PocketPlay Old Saves \(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: scratch) }
        var count = 0
        let known = storeURL(for: service).map { SyncStore.load(from: $0).records } ?? [:]
        let byFolder = Dictionary(grouping: files.filter { $0.name.contains("/") }, by: { String($0.name.split(separator: "/")[0]) })
        for (folder, entries) in byFolder {
            guard let save = entries.first(where: { $0.name == "\(folder)/\(folder).sav" }) else { continue }
            let local = scratch.appendingPathComponent(save.name)
            guard let game = library.matchingGame(for: local), let sha1 = game.sha1 else { continue }
            // Only a game with no save anywhere: none here, none in the cloud, and
            // none deleted (a save the player deleted stays deleted).
            if library.hasSave(game) || known[.save(sha1)] != nil || library.deletions.all[.save(sha1)] != nil { continue }
            for entry in entries where entry.name.hasSuffix(".sav") || entry.name.contains("/States/") {
                try await old.get(entry, to: scratch.appendingPathComponent(entry.name)) { _ in }
            }
            if FileHash.isBlank(local) { continue }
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
    var isOffline: Bool {
        #if DEBUG
        if SharedFolderCloud.isOffline { return true }
        #endif
        return lock.withLock { known && unsatisfied }
    }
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
                return .warning("The cloud's save couldn't be fetched: \(failure.1) Start the game without it?")
            }
            return .ready
        case .some(.failure(let error)):
            return .warning("The cloud couldn't be reached (\(error.localizedDescription)). Start the game without it?")
        case .none:
            return .warning("The cloud didn't answer in time. Start the game without it?")
        }
    }
}

/// Lets exactly one of several racers through.
private final class OnceGate: @unchecked Sendable {
    private let lock = NSLock()
    private var opened = false
    func open() -> Bool { lock.withLock { defer { opened = true }; return !opened } }
}
