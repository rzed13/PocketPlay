// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Settings › Import from Delta: brings in-game saves exported from, or synced by, the Delta emulator.
struct DeltaImportView: View {
    @EnvironmentObject private var library: GameLibrary
    @State private var picking = false
    @State private var summary: ImportSummary?

    var body: some View {
        Form {
            Section {
                Button {
                    picking = true
                } label: {
                    Label("Choose Saves…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Pick save files, a folder of them, or a .zip. Each save goes to its game: by the game's fingerprint where Delta Sync named it that way, otherwise by file name.")
            }
            Section("How") {
                step("1", "Add your games to PocketPlay first (the + in the library). A save needs its game here.")
                step("2", "In Delta, touch and hold a game, then Manage Save File › Export Save File, and save it to Files. Do this for each game.")
                step("3", "Or, if you use Delta Sync with Dropbox or Google Drive, open your Delta folder in Files and pick it whole. The GameSave-… files in it are each game's save.")
            }
            Section("Good to know") {
                Text("Nothing is replaced behind your back. If a game already has a different save, you choose which to keep, and a save that gets replaced is copied to Files › PocketPlay › Saves › Sync Backups first.")
                Text("Save states don't come over. Delta's states only work inside Delta, so use the game's own save (saving in the game, not a state) before you export.")
            }
            .font(.footnote)
        }
        .navigationTitle("Import from Delta")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): summary = library.importItems(urls)
            case .failure(let error): summary = ImportSummary(skipped: [error.localizedDescription])
            }
        }
        .alert(summary.map { $0.isEmpty ? "Nothing to Import" : $0.title } ?? "", isPresented: Binding(get: { summary != nil },
                                                                     set: { if !$0 { summary = nil } })) {
            Button("OK") { summary = nil }
        } message: {
            Text(message)
        }
    }

    private var message: String {
        guard let summary else { return "" }
        if summary.isEmpty { return "No save files were found in what you picked." }
        // Settings covers the library, which is where the questions are asked.
        return summary.message + (summary.needsAnswer ? "\n\nTap Done to go back to the library." : "")
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number).font(.headline).foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
    }
}
