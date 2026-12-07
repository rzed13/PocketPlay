// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import SwiftUI

/// App settings. Each one is stored in UserDefaults and takes effect straight away.
struct SettingsView: View {
    @AppStorage(SkinColor.storageKey) private var skinColor = SkinColor.classic.rawValue
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sync: SaveSyncManager
    @AppStorage(HapticsSetting.key) private var haptics = true
    @AppStorage(ResumeSetting.key) private var resume = true
    @AppStorage(BackgroundSetting.key) private var pauseInBackground = true

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Haptic Feedback", isOn: $haptics)
                } header: {
                    Text("Controls")
                } footer: {
                    Text("A light tap when you press an on-screen button.")
                }
                Section {
                    Toggle("Resume Where You Left Off", isOn: $resume)
                    Toggle("Pause When in Background", isOn: $pauseInBackground)
                } header: {
                    Text("Games")
                } footer: {
                    Text(gamesFooter)
                }
                Section {
                    NavigationLink {
                        SkinsView()
                    } label: {
                        LabeledContent("Skins", value: (SkinColor(rawValue: skinColor) ?? .classic).title)
                    }
                    NavigationLink("Audio") { AudioSettingsView() }
                    NavigationLink("Cores") { CoresView() }
                    NavigationLink {
                        SaveSyncView()
                    } label: {
                        LabeledContent("Save Sync", value: sync.service.title)
                    }
                    NavigationLink("Credits") { CreditsView() }
                }
                #if SHOW_DEV_TOOLS
                DeveloperSection()
                #endif
            }
            .navigationTitle("Settings")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
        }
    }

    private var gamesFooter: String {
        let resumeText = resume
            ? "Opening a game picks up exactly where you left it."
            : "Opening a game starts it fresh from the title screen. Your in-game saves load as usual, and your place is still kept if you turn this back on."
        let backgroundText = pauseInBackground
            ? "Leaving the app pauses the game."
            : "Leaving the app keeps the game running while its sound is on. iOS only allows this when Follow Silent Mode is off; otherwise the game still pauses."
        return resumeText + "\n\n" + backgroundText
    }
}

/// The "Resume Where You Left Off" setting.
enum ResumeSetting {
    static let key = "resumeWhereLeftOff"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

/// The "Pause When in Background" setting.
enum BackgroundSetting {
    static let key = "pauseInBackground"
    static var pauseInBackground: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}

// MARK: - Audio

struct AudioSettingsView: View {
    @AppStorage(AudioSettings.followSilentKey) private var followSilent = false
    @AppStorage(AudioSettings.mixKey) private var mix = false
    @AppStorage(AudioSettings.pauseOthersKey) private var pauseOthers = true

    var body: some View {
        Form {
            Section {
                Toggle("Follow Silent Mode", isOn: $followSilent)
            } footer: {
                Text(followSilent
                     ? "The ring/silent switch mutes games."
                     : "Games play sound even when your iPhone is set to silent.")
            }
            Section {
                Toggle("Mix With Other Audio", isOn: $mix)
                Toggle("Pause Other Audio When a Game Starts", isOn: $pauseOthers)
            } footer: {
                Text(mix
                     ? "Music and podcasts keep playing under the game sound."
                     : pauseOthers
                        ? "Starting a game pauses music and podcasts."
                        : "Music and podcasts keep playing, quieter, while a game runs.")
            }
        }
        .navigationTitle("Audio")
        // Mixing and pausing others are opposites: turning one on turns the other off.
        .onChange(of: mix) { on in
            if on { pauseOthers = false }
            AudioSettings.apply()
        }
        .onChange(of: pauseOthers) { on in
            if on { mix = false }
            AudioSettings.apply()
        }
        .onChange(of: followSilent) { _ in AudioSettings.apply() }
    }
}

// MARK: - Cores

/// The emulation core behind each supported system.
struct CoreInfo {
    let name: String
    let developer: String
    let version: String
    let license: String
    let notes: String

    static let mgba = CoreInfo(
        name: "mGBA",
        developer: "Jeffrey Pfau and contributors",
        version: CreditsView.coreVersion,
        license: "Mozilla Public License 2.0",
        notes: "Built unmodified from the official \(CreditsView.coreVersion) source. PocketPlay replaces mGBA's audio resampler (blip_buf) with its own, and talks to the core through its own small C wrapper.")
}

struct CoresView: View {
    /// Supported systems, named only to describe compatibility.
    private let systems = ["Game Boy", "Game Boy Color", "Game Boy Advance"]

    var body: some View {
        List {
            Section {
                ForEach(systems, id: \.self) { system in
                    NavigationLink {
                        CoreDetailView(system: system, core: .mgba)
                    } label: {
                        LabeledContent(system, value: CoreInfo.mgba.name)
                    }
                }
            } footer: {
                Text("The core is the part of the app that runs the games.")
            }
        }
        .navigationTitle("Cores")
    }
}

struct CoreDetailView: View {
    let system: String
    let core: CoreInfo

    var body: some View {
        List {
            Section {
                LabeledContent("Core", value: core.name)
                LabeledContent("System", value: system)
                LabeledContent("Developer", value: core.developer)
                LabeledContent("Version", value: core.version)
                LabeledContent("License", value: core.license)
            }
            Section {
                // Full licence text and source link live in Credits only.
                NavigationLink("View License") { CreditsView(focus: .emulationCore) }
            }
            Section("About This Build") {
                Text(core.notes).font(.subheadline)
            }
        }
        .navigationTitle(core.name)
        .navigationBarTitleDisplayMode(.inline)
    }
}

// MARK: - Save Sync

struct SaveSyncView: View {
    @EnvironmentObject private var sync: SaveSyncManager
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var running: RunningGame

    var body: some View {
        Form {
            if sync.service != .off {
                Section {
                    LabeledContent("Last Synced") {
                        if sync.isSyncing {
                            Text("Syncing…")
                        } else if let last = sync.lastSync {
                            Text(Self.lastSyncedFormatter.string(from: last))
                        } else {
                            Text("Never")
                        }
                    }
                    if let failure = sync.lastFailure, !sync.isSyncing {
                        Label("Last attempt failed: \(failure)", systemImage: "exclamationmark.triangle")
                            .font(.footnote)
                            .foregroundStyle(.red)
                    }
                }
            }
            Section {
                Picker("Sync Saves With", selection: $sync.service) {
                    ForEach(SaveSyncManager.Service.allCases) { Text($0.title).tag($0) }
                }
            } footer: {
                Text("Copies each game's in-game save and save-state slots 1–8 to a folder per game on the service, so you can carry on from another device. Anything changed in only one place is copied to the other. If it changed in both, you choose which to keep, and the one replaced is kept in Saves > Sync Backups. Syncs when the app opens or goes to the background, when you leave a game, and when you tap Sync Now. The automatic resume point stays on this iPhone.")
            }

            if sync.service == .googleDrive && GoogleDriveConfig.isConfigured {
                Section("Google Account") {
                    if sync.googleSignedIn {
                        LabeledContent("Signed In", value: sync.google.accountEmail ?? "Google Drive")
                        Button("Sign Out", role: .destructive) { sync.signOutOfGoogle() }
                    } else {
                        Button("Sign In to Google") { Task { await sync.signInToGoogle() } }
                    }
                }
            }

            if sync.service != .off && !sync.deferredConflicts.isEmpty {
                Section {
                    ForEach(sync.deferredConflicts) { conflict in
                        Button {
                            sync.ask(conflict)
                        } label: {
                            LabeledContent(sync.title(for: conflict, in: library),
                                           value: conflict.stateSlot.map { "Slot \($0) · Choose" } ?? "Save · Choose")
                        }
                        .foregroundStyle(.primary)
                    }
                } header: {
                    Text("Waiting for You")
                } footer: {
                    Text("These saves changed on this iPhone and in \(sync.service.title). Neither copy is touched until you choose.")
                }
            }

            if sync.service != .off {
                Section {
                    if let problem = sync.problem(with: sync.service) {
                        Label(problem, systemImage: "exclamationmark.circle")
                            .foregroundStyle(.secondary)
                    }
                    Button {
                        Task { await sync.sync(library: library, running: running) }
                    } label: {
                        HStack {
                            Text("Sync Now")
                            Spacer()
                            if sync.isSyncing { ProgressView() }
                        }
                    }
                    .disabled(sync.isSyncing || sync.problem(with: sync.service) != nil)
                } footer: {
                    if let message = sync.lastMessage {
                        Text(message)
                    }
                }
            }
        }
        .navigationTitle("Save Sync")
        .onAppear { sync.refreshAvailability() }
    }

    /// "Today at 12:55 PM", "Yesterday at…", or the date, in the phone's own language and time zone.
    private static let lastSyncedFormatter: DateFormatter = {
        let formatter = DateFormatter()
        formatter.dateStyle = .medium
        formatter.timeStyle = .short
        formatter.doesRelativeDateFormatting = true
        return formatter
    }()
}

// MARK: - Licence text

struct LicenseTextView: View {
    let title: String
    let file: String

    var body: some View {
        ScrollView {
            Text(Self.text(file))
                .font(.system(.footnote, design: .monospaced))
                .padding()
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    static func text(_ name: String) -> String {
        guard let url = Bundle.main.url(forResource: name, withExtension: "txt"),
              let text = try? String(contentsOf: url) else { return "Licence text missing from this build." }
        return text
    }
}
