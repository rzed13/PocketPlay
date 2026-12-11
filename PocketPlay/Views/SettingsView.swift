// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// App settings. Each one is stored in UserDefaults and takes effect straight away.
struct SettingsView: View {
    @AppStorage(SkinColor.storageKey) private var skinColor = SkinColor.classic.rawValue
    @Environment(\.dismiss) private var dismiss
    @EnvironmentObject private var sync: SaveSyncManager
    @AppStorage(HapticsSetting.key) private var haptics = true
    @AppStorage(ResumeSetting.key) private var resume = true
    @AppStorage(DuoLidSetting.key) private var pauseWhenDuoClosed = true
    @ObservedObject private var battery = BatterySaverMonitor.shared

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
                    NavigationLink("Gameplay") { GameplaySettingsView() }
                    NavigationLink("Library") { LibrarySettingsView() }
                    NavigationLink("Import from Delta") { DeltaImportView() }
                    if DuoLidSetting.applies {
                        Toggle("Pause DS Games When Closed", isOn: $pauseWhenDuoClosed)
                    }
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
                    NavigationLink("Display") { DisplaySettingsView() }
                    NavigationLink("Audio") { AudioSettingsView() }
                    NavigationLink {
                        HardwareSettingsView()
                    } label: {
                        if battery.isActive {
                            LabeledContent("Hardware", value: "Battery Saver On")
                        } else {
                            Text("Hardware")
                        }
                    }
                    NavigationLink("Cores") { CoresView() }
                    NavigationLink("Online Multiplayer") { OnlineMultiplayerView() }
                    NavigationLink {
                        SaveSyncView()
                    } label: {
                        LabeledContent("Save Sync", value: sync.service.title)
                    }
                    NavigationLink("User Guide") { UserGuideView() }
                    NavigationLink("What's New") { WhatsNewView(releases: ReleaseNotes.all) }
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
        let lidText = !DuoLidSetting.applies ? ""
            : pauseWhenDuoClosed ? " Closing the Duo sleeps a DS or 3DS game, like closing its lid; open it to carry on."
            : " DS and 3DS games keep playing on the cover screen when you close the Duo."
        return resumeText + " Leaving the app pauses the game." + lidText
    }
}

/// The "Resume Where You Left Off" setting.
enum ResumeSetting {
    static let key = "resumeWhereLeftOff"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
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
    @AppStorage(DisplaySettings.gbScaling) private var gbScaling = DisplayScaling.sharp.rawValue
    @AppStorage(DisplaySettings.snesScaling) private var snesScaling = DisplayScaling.sharp.rawValue
    @AppStorage(DisplaySettings.snesAspect) private var snesAspect = SNESAspect.pixelPerfect.rawValue
    @AppStorage(DisplaySettings.ndsScaling) private var ndsScaling = DisplayScaling.sharp.rawValue
    @AppStorage(DisplaySettings.ndsLCDGrid) private var ndsGrid = false
    @AppStorage(DisplaySettings.n3dsScaling) private var n3dsScaling = DisplayScaling.sharp.rawValue
    @AppStorage(DisplaySettings.n3dsResolution) private var n3dsResolution = 1

    var body: some View {
        Form {
            ScreenFitSettingsSection()

            Section {
                Picker("Screen Effect", selection: $filter) {
                    ForEach(ScreenFilter.allCases) { Text($0.title).tag($0.rawValue) }
                }
                .pickerStyle(.inline)
                .labelsHidden()
                TVEffectPicker(.gb)
                scalingPicker($gbScaling)
            } header: {
                Text("Game Boy, Game Boy Color & GBA")
            } footer: {
                Text("LCD Grid draws the gaps between pixels and a little of the slow fade of those screens. Colour Correction shows colours closer to how the Color and GBA screens looked.")
            }

            Section {
                TVEffectPicker(.snes)
                scalingPicker($snesScaling)
                Picker("Aspect Ratio", selection: $snesAspect) {
                    ForEach(SNESAspect.allCases) { Text($0.title).tag($0.rawValue) }
                }
            } header: {
                Text("SNES")
            } footer: {
                Text("4:3 stretches the picture to the shape TVs showed it; 8:7 keeps every pixel square.")
            }

            Section {
                scalingPicker($ndsScaling)
                Toggle("LCD Grid", isOn: $ndsGrid)
                TVEffectPicker(.nds)
            } header: {
                Text("DS")
            }

            Section {
                Picker("Resolution", selection: $n3dsResolution) {
                    ForEach(DisplaySettings.n3dsResolutions, id: \.self) { factor in
                        Text(factor == 1 ? "1× (Console)" : "\(factor)×").tag(factor)
                    }
                }
                scalingPicker($n3dsScaling)
                TVEffectPicker(.n3ds)
            } header: {
                Text("3DS")
            } footer: {
                Text("Higher resolutions draw 3D games more sharply but cost speed: without a JIT the 3DS already runs near the phone's limit. The resolution applies the next time a game is opened.")
            }

            Section {
            } footer: {
                Text("Scanlines darken the gaps between rows, as an old TV did; CRT adds the curved glass and the red, green and blue glow of its phosphors. Sharp keeps game pixels square; Smooth blends them. Each console's settings apply to that console only. Screenshots and save-state pictures always use the plain image.")
            }
        }
        .navigationTitle("Display")
    }

    private func scalingPicker(_ selection: Binding<String>) -> some View {
        Picker("Scaling", selection: selection) {
            ForEach(DisplayScaling.allCases) { Text($0.title).tag($0.rawValue) }
        }
        .pickerStyle(.segmented)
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
                notes: "A highly accurate GB and GBC core. Built unmodified from the official \(core.version) source (its emulation core only), with its own open-source boot ROMs. Battery saves are shared with mGBA, so you can switch back and forth; save states are not.",
                creditsEntry: .sameBoy)
        case .bsnes:
            return CoreInfo(
                core: .bsnes,
                developer: "byuu and the bsnes team",
                license: "GNU General Public License v3 or later",
                website: URL(string: "https://github.com/bsnes-emu/bsnes")!,
                notes: "Runs SNES games, using its fast scanline renderer. Built from the official source with PocketPlay's own frontend; the sound chip's boot program is PocketPlay's own replacement, so no console system software is included. Games with extra chips whose firmware isn't in the game file won't start.",
                creditsEntry: .bsnes)
        case .melonDS:
            return CoreInfo(
                core: .melonDS,
                developer: "the melonDS team",
                license: "GNU General Public License v3 or later",
                website: URL(string: "https://melonds.kuribo64.net")!,
                notes: "Runs DS games with its interpreter and software renderer (no JIT), and its own free replacement for the console's BIOS. The console's settings memory is built by the app, so no system files are needed. Built unmodified from the official \(core.version) source with PocketPlay's own frontend.",
                creditsEntry: .melonDS)
        case .azahar:
            return CoreInfo(
                core: .azahar,
                developer: "the Azahar and Citra teams",
                license: "GNU General Public License v3 or later",
                website: URL(string: "https://azahar-emu.org")!,
                notes: "Runs 3DS games with its FastInterp interpreter (no JIT) and draws them with Vulkan through MoltenVK. No console keys, system files or firmware are included, so only games that aren't encrypted can be opened. Built from the official \(core.version) source with a few small changes for iPhone (listed in the source) and PocketPlay's own frontend.",
                creditsEntry: .azahar)
        }
    }
}

struct CoresView: View {
    @AppStorage(CoreSetting.key(for: .gb)) private var gbCore = EmulationCore.mgba.rawValue
    @AppStorage(CoreSetting.key(for: .gbc)) private var gbcCore = EmulationCore.mgba.rawValue

    var body: some View {
        List {
            Section {
                picker("GB", selection: $gbCore)
                picker("GBC", selection: $gbcCore)
                LabeledContent("GBA", value: EmulationCore.mgba.name)
                LabeledContent("SNES", value: EmulationCore.bsnes.name)
                LabeledContent("DS", value: EmulationCore.melonDS.name)
                LabeledContent("3DS", value: EmulationCore.azahar.name)
            } footer: {
                Text("The core is the part of the app that runs the games. A change applies the next time you start a game. Save states only load in the core that made them; GB and GBC battery saves work in both.")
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
            ForEach(EmulationCore.allCases.filter { $0.platforms.contains(.gb) }) { core in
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
    @State private var choosing: GameConflict?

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
                    if let progress = sync.setupProgress, !sync.isSetUp {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Setting up sync: \(progress.done) of \(progress.total)")
                            ProgressView(value: Double(progress.done), total: Double(max(progress.total, 1)))
                            Text("Downloading your saves and states. Games can be played meanwhile; a game whose save hasn't arrived yet waits for it.")
                                .font(.caption)
                                .foregroundStyle(.secondary)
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
                // Turned on (or switched): everything in the cloud comes down now.
                .onChange(of: sync.service) { service in
                    guard service != .off else { return }
                    Task { await sync.sync(library: library, running: running) }
                }
            } footer: {
                Text("Keeps each game's in-game save, resume point and save states the same on all your devices. Games are matched by their file's contents, not their names. Turned on, everything in the cloud is downloaded straight away; after that, saves sync when the app opens, when you leave a game and when it goes to the background, so games start at once. A save missing here is fetched again, never deleted from the cloud; only deleting a game or a state in the app deletes it everywhere. If a game was played here and elsewhere since the last sync, it's marked Conflicted until you choose. Copies replaced here go to Saves > Sync Backups, and the cloud keeps each save's last 5 versions.")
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

            if sync.service != .off && !sync.conflicts.isEmpty {
                Section {
                    ForEach(sync.conflicts) { conflict in
                        Button {
                            choosing = conflict
                        } label: {
                            LabeledContent {
                                Text("Choose")
                            } label: {
                                Label(sync.title(for: conflict, in: library), systemImage: "exclamationmark.triangle.fill")
                                    .labelStyle(ConflictLabelStyle())
                            }
                        }
                        .foregroundStyle(.primary)
                        .disabled(sync.isResolving)
                    }
                } header: {
                    Text("Conflicted")
                } footer: {
                    Text("These games were played on this iPhone and on another device since they last synced. Neither copy is touched until you choose. The save, resume point and save states stay together; if you keep the cloud's, this iPhone's goes to Saves > Sync Backups, and if you keep this iPhone's, the cloud keeps the other in its history.")
                }
            }

            if sync.service != .off {
                Section {
                    TextField("Device Name", text: $sync.deviceName)
                        .textInputAutocapitalization(.words)
                        .autocorrectionDisabled()
                } header: {
                    Text("This Device")
                } footer: {
                    Text("Shown on your other devices when they have to choose between copies.")
                }
            }

            if sync.service != .off { GameSyncSection() }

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
                    GameTransferStatus()
                } footer: {
                    if let message = sync.lastMessage {
                        Text(message)
                    }
                }
            }
        }
        .navigationTitle("Save Sync")
        .onAppear { sync.refreshAvailability() }
        .confirmationDialog(choosing.map { "Keep which saves for \(sync.title(for: $0, in: library))?" } ?? "",
                            isPresented: Binding(get: { choosing != nil }, set: { if !$0 { choosing = nil } }),
                            titleVisibility: .visible, presenting: choosing) { conflict in
            Button("This iPhone — saved \(Self.savedFormatter.string(from: conflict.localSavedAt))") {
                Task { await sync.resolve(conflict, keeping: .keepLocal, library: library, running: running) }
            }
            Button("\(conflict.cloudDevice) — saved \(Self.savedFormatter.string(from: conflict.cloudSavedAt))") {
                Task { await sync.resolve(conflict, keeping: .keepCloud, library: library, running: running) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Its save, resume point and save states are kept together. The other copy is kept too: in Saves > Sync Backups, or in the cloud's history.")
        }
    }

    static let savedFormatter: DateFormatter = {
        let f = DateFormatter()
        f.dateStyle = .medium
        f.timeStyle = .short
        f.doesRelativeDateFormatting = true
        return f
    }()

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

/// The warning icon in orange beside the game's name.
private struct ConflictLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(spacing: 8) {
            configuration.icon.foregroundStyle(.orange)
            configuration.title
        }
    }
}
