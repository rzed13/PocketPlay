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
    @AppStorage(ScreenFilter.key) private var screenFilter = ScreenFilter.none.rawValue

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle("Haptic Feedback", isOn: $haptics)
                    NavigationLink("Controllers") { ControllersView() }
                } header: {
                    Text("Controls")
                } footer: {
                    Text("A light tap when you press an on-screen button. Controllers sets the buttons on game controllers and keyboards.")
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
                    NavigationLink {
                        DisplaySettingsView()
                    } label: {
                        LabeledContent("Display", value: (ScreenFilter(rawValue: screenFilter) ?? .none).title)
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

// MARK: - Display

struct DisplaySettingsView: View {
    @AppStorage(ScreenFilter.key) private var filter = ScreenFilter.none.rawValue

    var body: some View {
        Form {
            Section {
                Picker("Screen Effect", selection: $filter) {
                    ForEach(ScreenFilter.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
            } header: {
                Text("Screen Effect")
            } footer: {
                Text("LCD Grid draws the gaps between pixels and a little of the slow fade of a handheld screen. Colour Correction shows colours closer to how the colour and advance handhelds' screens looked (original Game Boy games are left as they are). Screenshots and save-state pictures always use the plain image.")
            }
        }
        .navigationTitle("Display")
    }
}

// MARK: - Cores

/// What Settings › Cores says about each emulation core.
struct CoreInfo {
    let core: EmulationCore
    let developer: String
    let license: String
    let website: URL
    let notes: String
    let creditsEntry: CreditsView.Entry

    var name: String { core.name }
    var version: String { core.version }

    static func of(_ core: EmulationCore) -> CoreInfo {
        switch core {
        case .mgba:
            return CoreInfo(
                core: .mgba,
                developer: "Jeffrey Pfau and contributors",
                license: "Mozilla Public License 2.0",
                website: URL(string: "https://mgba.io")!,
                notes: "Built unmodified from the official \(core.version) source. PocketPlay replaces mGBA's audio resampler (blip_buf) with its own, and talks to the core through its own small C wrapper.",
                creditsEntry: .emulationCore)
        case .sameboy:
            return CoreInfo(
                core: .sameboy,
                developer: "Lior Halphon",
                license: "Expat (MIT) License",
                website: URL(string: "https://sameboy.github.io")!,
                notes: "A highly accurate Game Boy and Game Boy Color core. Built unmodified from the official \(core.version) source (its emulation core only), with its own open-source boot ROMs. Battery saves are shared with mGBA, so you can switch back and forth; save states are not.",
                creditsEntry: .sameBoy)
        }
    }
}

struct CoresView: View {
    @AppStorage(CoreSetting.key(for: .gb)) private var gbCore = EmulationCore.mgba.rawValue
    @AppStorage(CoreSetting.key(for: .gbc)) private var gbcCore = EmulationCore.mgba.rawValue

    var body: some View {
        List {
            Section {
                picker("Game Boy", selection: $gbCore)
                picker("Game Boy Color", selection: $gbcCore)
                LabeledContent("Game Boy Advance", value: EmulationCore.mgba.name)
            } footer: {
                Text("The core is the part of the app that runs the games. A change applies the next time you start a game. Save states only load in the core that made them; battery saves work in both.")
            }
            Section("About the Cores") {
                ForEach(EmulationCore.allCases) { core in
                    NavigationLink {
                        CoreDetailView(info: .of(core))
                    } label: {
                        LabeledContent(core.name, value: core.version)
                    }
                }
            }
        }
        .navigationTitle("Cores")
    }

    private func picker(_ system: String, selection: Binding<String>) -> some View {
        Picker(system, selection: selection) {
            ForEach(EmulationCore.allCases) { core in
                Text(core == .mgba ? "\(core.name) (Default)" : core.name).tag(core.rawValue)
            }
        }
    }
}

struct CoreDetailView: View {
    let info: CoreInfo

    var body: some View {
        List {
            Section {
                LabeledContent("Core", value: info.name)
                LabeledContent("Systems", value: info.core.platforms.map(\.displayName).joined(separator: ", "))
                LabeledContent("Developer", value: info.developer)
                LabeledContent("Version", value: info.version)
                LabeledContent("License", value: info.license)
            }
            Section {
                Link("Website", destination: info.website)
                // Full licence text and source link live in Credits.
                NavigationLink("View License") { CreditsView(focus: info.creditsEntry) }
            }
            Section("About This Build") {
                Text(info.notes).font(.subheadline)
            }
        }
        .navigationTitle(info.name)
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
