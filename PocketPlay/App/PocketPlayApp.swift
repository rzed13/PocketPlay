// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

@main
struct PocketPlayApp: App {
    @StateObject private var library = GameLibrary()
    /// Takes TV and external-display scenes for `TVOutput`.
    @UIApplicationDelegateAdaptor(AppDelegate.self) private var appDelegate
    @StateObject private var running = RunningGame()
    @StateObject private var sync = SaveSyncManager()
    @Environment(\.scenePhase) private var scenePhase

    init() {
        // The GB colour palette setting was removed; forget any choice saved by an earlier build.
        UserDefaults.standard.removeObject(forKey: "display.gbPalette")
    }

    var body: some Scene {
        WindowGroup {
            LibraryView()
                .environmentObject(library)
                .environmentObject(running)
                .environmentObject(sync)
                // Games opened from the Files app or shared from other apps.
                .onOpenURL { url in
                    if url.isFileURL { library.importFiles([url]) }
                    // The home-screen widget: pocketplay://play/<game>.
                    if let id = WidgetShelf.gameID(in: url) { ShortcutLaunch.shared.pending = id }
                }
                .task {
                    library.refreshWidget()
                    // Keep the DS online servers' addresses current (at most once a day).
                    if library.games.contains(where: { $0.platform == .nds }) { await DSOnline.refreshList() }
                }
                .onAppear {
                    // Leaving a game (Home or close) sends what was just saved.
                    running.onLeftGame = { [weak library, weak running, weak sync] in
                        guard let library, let running, let sync else { return }
                        Task { await sync.sync(library: library, running: running) }
                    }
                }
        }
        .onChange(of: scenePhase) { phase in
            switch phase {
            case .active:
                // Pick up games and saves added in the Files app while we were away.
                library.refreshFilesFolder()
                // Bring saves up to date with the chosen sync service, if any.
                Task { await sync.sync(library: library, running: running) }
            case .background:
                syncInBackground()
            default:
                break
            }
        }
    }

    /// Going to the background: ask iOS for time to finish uploading. Conflicts
    /// found now are asked about when the app is next opened.
    private func syncInBackground() {
        guard sync.service != .off else { return }
        var task = UIBackgroundTaskIdentifier.invalid
        let finish = {
            guard task != .invalid else { return }
            UIApplication.shared.endBackgroundTask(task)
            task = .invalid
        }
        task = UIApplication.shared.beginBackgroundTask(withName: "Save Sync") { finish() }
        Task {
            await sync.sync(library: library, running: running)
            await MainActor.run { finish() }
        }
    }
}
