// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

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
            pendingConflicts = []
            deferredConflicts = savedDeferredConflicts()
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
    /// Saves that changed on both sides and need the player to pick a copy, asked one at a time.
    @Published private(set) var pendingConflicts: [SyncConflict] = []
    /// Conflicts the player chose to decide later.
    @Published private(set) var deferredConflicts: [SyncConflict] = []
    @Published private(set) var isResolving = false
    /// While Settings is open it covers the library, so the conflict prompt is shown from there.
    @Published var settingsOpen = false

    let google = GoogleDriveProvider()
    let iCloud = ICloudDriveProvider()

    init() {
        let defaults = UserDefaults.standard
        let chosen = Service(rawValue: defaults.string(forKey: Self.serviceKey) ?? "") ?? .off
        if let legacy = defaults.object(forKey: Self.legacyLastSyncKey) as? Date {
            if chosen != .off { defaults.set(legacy, forKey: Self.lastSyncKey(chosen)) }
            defaults.removeObject(forKey: Self.legacyLastSyncKey)
        }
        service = chosen
        googleSignedIn = google.isSignedIn
        loadSyncHistory()
        refreshAvailability()
        deferredConflicts = savedDeferredConflicts()
    }

    private var provider: SaveSyncProvider? {
        switch service {
        case .off: return nil
        case .iCloud: return iCloud
        case .googleDrive: return google
        }
    }

    /// Where the engine keeps what each service last agreed with this device.
    private func stateURL(for service: Service) -> URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        // "v2": per-game folders with save states. Version 1 kept bare .sav names.
        return support.appendingPathComponent("Save Sync/\(service.rawValue)-v2.json")
    }

    private func savedDeferredConflicts() -> [SyncConflict] {
        guard service != .off else { return [] }
        return SyncState.load(from: stateURL(for: service)).deferred.values.sorted { $0.name < $1.name }
    }

    private func engine(library: GameLibrary) -> SaveSyncEngine? {
        guard let provider else { return nil }
        return SaveSyncEngine(catalog: LibraryCatalog(library: library),
                              backupsFolder: library.savesFolder.appendingPathComponent("Sync Backups", isDirectory: true),
                              stateURL: stateURL(for: service), provider: provider)
    }

    private func game(for conflict: SyncConflict, in library: GameLibrary) -> Game? {
        library.games.first { LibraryCatalog.gameFolder(forSave: library.saveURL(for: $0)) == conflict.gameFolder }
    }

    /// The game a conflict belongs to, for showing its name.
    func title(for conflict: SyncConflict, in library: GameLibrary) -> String {
        game(for: conflict, in: library)?.title ?? conflict.gameFolder
    }

    /// "the save" or "the Slot 3 state", for messages.
    func itemDescription(for conflict: SyncConflict) -> String {
        conflict.stateSlot.map { "Slot \($0) state" } ?? "save"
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
                : "Needs iCloud on this iPhone and the app's iCloud permission, which comes with the paid developer account."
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
    }

    func signOutOfGoogle() {
        google.signOut()
        googleSignedIn = false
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
        guard let engine = engine(library: library) else { return }
        // Put the open game's latest in-game save on disk so it can be sent.
        await running.flushSave()
        do {
            let report = try await engine.run()
            clearResumePoints(for: report.downloaded, in: library)
            // New conflicts join any still on screen; the prompt asks one at a time.
            for conflict in report.conflicts where !pendingConflicts.contains(where: { $0.name == conflict.name }) {
                pendingConflicts.append(conflict)
            }
            deferredConflicts = engine.deferredConflicts()
            lastMessage = report.summary
            if !report.skipped.isEmpty {
                let games = Set(report.skipped.map(SaveSyncEngine.gameFolder(of:))).sorted().map { folder in
                    library.games.first { LibraryCatalog.gameFolder(forSave: library.saveURL(for: $0)) == folder }?.title ?? folder
                }
                lastMessage = (lastMessage ?? "") + " Waiting on \(games.joined(separator: ", ")): the cloud has newer files, but the game is open. Close it (✕ on the Resume bar) to bring them in."
            }
            lastSync = Date()
            lastFailure = nil
            UserDefaults.standard.set(lastSync, forKey: Self.lastSyncKey(service))
            UserDefaults.standard.removeObject(forKey: Self.lastFailureKey(service))
        } catch {
            lastMessage = "Sync failed: \(error.localizedDescription)"
            lastFailure = error.localizedDescription
            UserDefaults.standard.set(lastFailure, forKey: Self.lastFailureKey(service))
        }
    }

    private func loadSyncHistory() {
        lastSync = UserDefaults.standard.object(forKey: Self.lastSyncKey(service)) as? Date
        lastFailure = UserDefaults.standard.string(forKey: Self.lastFailureKey(service))
    }

    /// Takes a conflict off the prompt straight away, before the async work starts.
    func beginResolving(_ conflict: SyncConflict) {
        isResolving = true
        pendingConflicts.removeAll { $0.name == conflict.name }
    }

    /// Settles a conflict by keeping one copy; the other is kept in Sync Backups.
    /// If the game is open it's closed first, so it can't write its old save back.
    func resolve(_ conflict: SyncConflict, keeping choice: SaveSyncEngine.Choice,
                 library: GameLibrary, running: RunningGame) async {
        guard let engine = engine(library: library) else { return }
        isResolving = true
        defer { isResolving = false }
        pendingConflicts.removeAll { $0.name == conflict.name }

        if conflict.stateSlot == nil, let current = running.current,
           LibraryCatalog.gameFolder(forSave: library.saveURL(for: current.game)) == conflict.gameFolder {
            await withCheckedContinuation { continuation in running.end { continuation.resume() } }
        }
        let title = title(for: conflict, in: library), item = itemDescription(for: conflict)
        do {
            if try await engine.resolve(conflict, keeping: choice) {
                clearResumePoints(for: [conflict.name], in: library)
            }
            lastMessage = choice == .keepLocal
                ? "Kept the iPhone \(item) for \(title). The cloud copy is in Sync Backups."
                : "Kept the cloud \(item) for \(title). The iPhone copy is in Sync Backups."
        } catch {
            lastMessage = "Couldn't settle \(title): \(error.localizedDescription)"
        }
        deferredConflicts = engine.deferredConflicts()
    }

    /// Brings a put-off conflict back so the player can choose now.
    func ask(_ conflict: SyncConflict) {
        guard !pendingConflicts.contains(conflict) else { return }
        pendingConflicts.insert(conflict, at: 0)
    }

    /// Leaves both copies alone for now. It's listed in Save Sync until decided,
    /// and asked again only if either copy changes.
    func decideLater(_ conflict: SyncConflict, library: GameLibrary) {
        pendingConflicts.removeAll { $0.name == conflict.name }
        guard let engine = engine(library: library) else { return }
        try? engine.postpone(conflict)
        deferredConflicts = engine.deferredConflicts()
    }

    /// A game whose battery save was replaced starts from that save, not an older snapshot.
    private func clearResumePoints(for keys: [String], in library: GameLibrary) {
        let folders = Set(keys.filter { $0.hasSuffix(".sav") }.map(SaveSyncEngine.gameFolder(of:)))
        for game in library.games where folders.contains(LibraryCatalog.gameFolder(forSave: library.saveURL(for: game))) {
            SaveStateStore(folder: library.statesFolder(for: game)).delete(SaveStateStore.autoSlot)
        }
    }
}
