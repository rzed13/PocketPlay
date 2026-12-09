// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Gameplay: automatic save states, rewind and screenshots.
struct GameplaySettingsView: View {
    @AppStorage(AutoStateSetting.key) private var autoStates = false
    @AppStorage(AutoStateSetting.intervalKey) private var autoMinutes = 5
    @AppStorage(RewindSetting.key) private var rewind = false
    @AppStorage(ScreenshotSetting.key) private var screenshotScale = 4

    var body: some View {
        Form {
            Section {
                Toggle("Automatic Save States", isOn: $autoStates)
                if autoStates {
                    Picker("Every", selection: $autoMinutes) {
                        ForEach(AutoStateSetting.intervals, id: \.self) { Text("\($0) Minutes").tag($0) }
                    }
                }
            } footer: {
                Text("Saves a state every few minutes of play and keeps the last \(SaveStateStore.automaticKept) for each game, under Save States › Automatic. They stay on this device; keep one to make it a save state that syncs.")
            }
            Section {
                Toggle("Rewind", isOn: $rewind)
            } footer: {
                Text("Hold the rewind button to go back up to about 30 seconds. It keeps snapshots of the game in memory as you play, which uses a little more battery. Not available for 3DS games.")
            }
            Section {
                Picker("Screenshot Size", selection: $screenshotScale) {
                    Text("Original").tag(1)
                    Text("4x, Sharp Pixels").tag(4)
                }
            } footer: {
                Text("Screenshots go to Photos and to Screenshots in the Files app.")
            }
        }
        .navigationTitle("Gameplay")
    }
}

/// Settings › Library: which pages the library shows.
struct LibrarySettingsView: View {
    @AppStorage(LibraryPage.showRecentKey) private var showRecent = true
    @AppStorage(LibraryPage.showFavoritesKey) private var showFavorites = true

    var body: some View {
        Form {
            Section {
                Toggle("Show All", isOn: $showRecent)
                Toggle("Show Favorites", isOn: $showFavorites)
            } header: {
                Text("Pages")
            } footer: {
                Text("All lists every game; sort it by name, recently played, date added or console. Favorites shows the games you star (touch and hold a game). Each console has a page of its own.")
            }
        }
        .navigationTitle("Library")
    }
}
