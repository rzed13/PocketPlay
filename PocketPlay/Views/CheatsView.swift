// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Pause menu › Cheats: the game's cheats, each switched on or off. They sync
/// with the game's saves.
struct CheatsView: View {
    let store: CheatStore
    let session: EmulatorSession
    let platform: GamePlatform

    @Environment(\.dismiss) private var dismiss
    @State private var cheats: [Cheat] = []
    @State private var editing: Cheat?

    var body: some View {
        NavigationStack {
            List {
                if cheats.isEmpty {
                    Text("No cheats yet. Tap + to add a code.").foregroundStyle(.secondary)
                }
                ForEach($cheats) { $cheat in
                    Toggle(isOn: $cheat.enabled) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(cheat.name.isEmpty ? "Cheat" : cheat.name)
                            Text(cheat.format.title).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    .contentShape(Rectangle())
                    .swipeActions {
                        Button("Delete", role: .destructive) { cheats.removeAll { $0.id == cheat.id } }
                        Button("Edit") { editing = cheat }.tint(.blue)
                    }
                }
                .onDelete { cheats.remove(atOffsets: $0) }
            }
            .navigationTitle("Cheats")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button { editing = Cheat(name: "", code: "", format: CheatFormat.formats(for: platform).first ?? .actionReplay) } label: {
                        Image(systemName: "plus")
                    }
                    .accessibilityLabel("Add Cheat")
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear { cheats = store.load() }
            .onChange(of: cheats) { updated in
                store.save(updated)
                CheatStore.apply(updated, to: session)
            }
            .sheet(item: $editing) { cheat in
                CheatEditor(cheat: cheat, platform: platform) { saved in
                    if let index = cheats.firstIndex(where: { $0.id == saved.id }) {
                        cheats[index] = saved
                    } else {
                        cheats.append(saved)
                    }
                }
            }
        }
    }
}

private struct CheatEditor: View {
    @State var cheat: Cheat
    let platform: GamePlatform
    let onSave: (Cheat) -> Void
    @Environment(\.dismiss) private var dismiss

    private var problem: String? {
        if case .failure(let problem) = CheatParser.normalize(cheat.code, format: cheat.format, platform: platform) {
            return problem.localizedDescription
        }
        return nil
    }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("Name", text: $cheat.name)
                    Picker("Type", selection: $cheat.format) {
                        ForEach(CheatFormat.formats(for: platform)) { Text($0.title).tag($0) }
                    }
                }
                Section {
                    TextEditor(text: $cheat.code)
                        .font(.body.monospaced())
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .frame(minHeight: 120)
                } header: {
                    Text("Code")
                } footer: {
                    if !cheat.code.isEmpty, let problem {
                        Text(problem).foregroundStyle(.red)
                    } else {
                        Text("One code a line, like \(cheat.format.example(for: platform)).")
                    }
                }
            }
            .navigationTitle(cheat.name.isEmpty ? "New Cheat" : cheat.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Save") {
                        if case .success(let lines) = CheatParser.normalize(cheat.code, format: cheat.format, platform: platform) {
                            cheat.code = lines.joined(separator: "\n")
                        }
                        onSave(cheat)
                        dismiss()
                    }
                    .disabled(problem != nil)
                }
            }
        }
    }
}
