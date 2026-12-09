// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Library › (touch and hold a game) › Game Settings: favorite, the game's own
/// settings and its ROM patches. All of it syncs with the game.
struct GameInfoView: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @State private var addingPatch = false
    @State private var patchMessage: String?

    private var extras: GameExtras { library.extras(for: game) }
    private var settings: GameSettings { extras.settings }

    private func setting<Value>(_ path: WritableKeyPath<GameSettings, Value>) -> Binding<Value> {
        Binding(get: { library.extras(for: game).settings[keyPath: path] },
                set: { value in library.updateExtras(of: game) { $0.settings[keyPath: path] = value } })
    }

    private var cores: [EmulationCore] { EmulationCore.allCases.filter { $0.platforms.contains(game.platform) } }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    LabeledContent("Console", value: game.platform.displayName)
                    LabeledContent("File", value: game.romFileName)
                    Toggle("Favorite", isOn: Binding(get: { library.isFavorite(game) },
                                                     set: { library.setFavorite(game, $0) }))
                }

                Section {
                    if cores.count > 1 {
                        Picker("Core", selection: setting(\.core)) {
                            Text("Default").tag(String?.none)
                            ForEach(cores) { Text($0.name).tag(String?.some($0.rawValue)) }
                        }
                    }
                    Picker("Screen Effect", selection: setting(\.screenEffect)) {
                        Text("Default").tag(GameScreenEffect?.none)
                        ForEach(GameScreenEffect.choices(for: game.platform)) { Text($0.title).tag(GameScreenEffect?.some($0)) }
                    }
                    Picker("Starting Speed", selection: setting(\.speed)) {
                        Text("Default").tag(Int?.none)
                        ForEach(EmulatorSession.speeds, id: \.self) { Text($0 == 1 ? "Normal" : "\($0)x").tag(Int?.some($0)) }
                    }
                    Picker("Skin Color", selection: setting(\.skinColor)) {
                        Text("Default").tag(String?.none)
                        ForEach(SkinColor.allCases) { Text($0.title).tag(String?.some($0.rawValue)) }
                    }
                    if !game.platform.hasTouchScreen {
                        Picker("Stretch to Fill", selection: setting(\.stretch)) {
                            Text("Default").tag(Bool?.none)
                            Text("On").tag(Bool?.some(true))
                            Text("Off").tag(Bool?.some(false))
                        }
                    }
                    Toggle("Own Volume", isOn: Binding(get: { settings.volume != nil },
                                                       set: { on in library.updateExtras(of: game) { $0.settings.volume = on ? 1 : nil } }))
                    if let volume = settings.volume {
                        HStack {
                            Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                            Slider(value: Binding(get: { volume },
                                                  set: { value in library.updateExtras(of: game) { $0.settings.volume = value } }),
                                   in: 0...1)
                                .accessibilityLabel("Volume")
                            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.secondary)
                        }
                    }
                    if !settings.isDefault {
                        Button("Reset to Defaults") { library.updateExtras(of: game) { $0.settings = GameSettings() } }
                    }
                } header: {
                    Text("Settings for This Game")
                } footer: {
                    Text("Default follows Settings. Changes apply the next time the game starts.")
                }

                Section {
                    ForEach(extras.patches) { patch in
                        PatchRow(patch: patch, game: game)
                    }
                    .onDelete { offsets in
                        for patch in offsets.map({ extras.patches[$0] }) { library.removePatch(patch, from: game) }
                    }
                    .onMove { from, to in
                        library.movePatches(of: game, from: from, to: to)
                    }
                    Button { addingPatch = true } label: { Label("Add Patch…", systemImage: "plus") }
                } header: {
                    HStack {
                        Text("Patches")
                        Spacer()
                        if extras.patches.count > 1 {
                            EditButton().font(.subheadline).textCase(nil)
                        }
                    }
                } footer: {
                    Text("IPS, BPS or UPS patches, such as translations and fixes. They're applied when the game starts; the game file itself isn't changed. Patches are applied in this order: tap Edit and drag to change it.")
                }
            }
            .navigationTitle(game.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .fileImporter(isPresented: $addingPatch, allowedContentTypes: ROMPatcher.fileTypes) { result in
                switch result {
                case .success(let url):
                    do {
                        let patch = try library.addPatch(url, to: game)
                        patchMessage = "Added \(patch.name)."
                    } catch {
                        patchMessage = error.localizedDescription
                    }
                case .failure(let error):
                    patchMessage = error.localizedDescription
                }
            }
            .alert(patchMessage ?? "", isPresented: Binding(get: { patchMessage != nil }, set: { if !$0 { patchMessage = nil } })) {
                Button("OK") { patchMessage = nil }
            }
        }
    }
}

private struct PatchRow: View {
    let patch: GamePatch
    let game: Game
    @EnvironmentObject private var library: GameLibrary

    private func binding(_ path: WritableKeyPath<GamePatch, Bool>) -> Binding<Bool> {
        Binding(get: { patch[keyPath: path] }, set: { value in
            library.updateExtras(of: game) { extras in
                guard let index = extras.patches.firstIndex(where: { $0.id == patch.id }) else { return }
                extras.patches[index][keyPath: path] = value
            }
        })
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Toggle(isOn: binding(\.enabled)) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(patch.name)
                    Text(patch.format.uppercased()).font(.caption).foregroundStyle(.secondary)
                }
            }
            if patch.enabled {
                Toggle("Use Separate Save for This Patch", isOn: binding(\.separateSave))
                    .font(.footnote)
            }
        }
    }
}

extension ROMPatcher {
    /// What the patch picker offers (IPS, BPS and UPS files, by extension).
    static let fileTypes: [UTType] = ["ips", "bps", "ups"].compactMap { UTType(filenameExtension: $0) } + [.data]
}
