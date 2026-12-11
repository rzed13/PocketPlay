// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Settings › Import from Delta: brings in-game saves exported from, or synced by, the Delta emulator.
struct DeltaImportView: View {
    @EnvironmentObject private var library: GameLibrary
    @StateObject private var model = DeltaImportModel()
    @State private var picking = false

    var body: some View {
        Form {
            Section {
                Button {
                    picking = true
                } label: {
                    Label("Choose Saves…", systemImage: "square.and.arrow.down")
                }
            } footer: {
                Text("Pick save files (.sav, .srm, .dsv), a folder of them, or a .zip. You see each save with its game's name before anything is imported. Saves are matched by the game's fingerprint (Delta Sync names), then by file name; any left over you match yourself.")
            }
            if let result = model.result {
                Section {
                    Label(result.isEmpty ? "Nothing to Import" : result.title,
                          systemImage: result.needsAnswer ? "questionmark.circle.fill" : "checkmark.circle.fill")
                        .font(.headline)
                    Text(message).font(.subheadline)
                    Button("Dismiss") { model.result = nil }
                } header: {
                    Text("Last Import")
                }
            }
            if !library.pendingSaveImports.isEmpty {
                Section {
                    ForEach(library.pendingSaveImports) { pending in
                        VStack(alignment: .leading, spacing: 8) {
                            Text(pending.title).font(.headline)
                            Text("Already has a save. Keep it, or use \(pending.droppedName)? The one you don't use is copied to Sync Backups. Using the imported save also clears the game's save states and resume point (copied to Sync Backups).")
                                .font(.footnote).foregroundStyle(.secondary)
                            HStack {
                                Button("Keep Current Save") { choose(pending, useImported: false) }
                                Spacer()
                                Button("Use Imported Save") { choose(pending, useImported: true) }.bold()
                            }
                            .buttonStyle(.bordered)
                        }
                        .padding(.vertical, 4)
                    }
                } header: {
                    Text("Choose a Save")
                }
            }
            if model.scanning {
                Section { HStack { ProgressView(); Text("Reading saves…").padding(.leading, 8) } }
            }
            if !model.candidates.isEmpty {
                Section {
                    ForEach(model.candidates) { candidate in
                        row(candidate)
                    }
                    Button {
                        model.importSelected(into: library)
                    } label: {
                        Text(model.readyCount == 1 ? "Import 1 Save" : "Import \(model.readyCount) Saves").bold()
                    }
                    .disabled(model.readyCount == 0 || model.importing)
                } header: {
                    Text("Found \(model.candidates.count) \(model.candidates.count == 1 ? "Save" : "Saves")")
                } footer: {
                    Text("Tick the saves to import. A save whose game couldn't be found needs you to pick the game.\n\nImporting a save for a game clears that game's save states and resume point, so it starts from the imported save. They're copied to Sync Backups, not erased.")
                }
            }
            if !model.skipped.isEmpty && !model.candidates.isEmpty {
                Section("Skipped") { ForEach(model.skipped, id: \.self) { Text($0).font(.footnote) } }
            }
            Section("How") {
                step("1", "Add your games to PocketPlay first (the + in the library). A save needs its game here.")
                step("2", "In Delta, touch and hold a game, then Manage Save File › Export Save File, and save it to Files. Do this for each game.")
                step("3", "Or, if you use Delta Sync with Dropbox or Google Drive, open your Delta folder in Files and pick it whole. The GameSave-… files in it are each game's save.")
            }
            Section("Good to know") {
                Text("Nothing is replaced behind your back. If a game already has a different save, you choose which to keep, and a save that gets replaced is copied to Files › PocketPlay › Saves › Sync Backups first. A game that takes an imported save also has its save states and resume point cleared, copied to Sync Backups the same way.")
                Text("Delta's save states don't come over. Delta's states only work inside Delta, so use the game's own save (saving in the game, not a state) before you export.")
            }
            .font(.footnote)
        }
        .navigationTitle("Import from Delta")
        .navigationBarTitleDisplayMode(.inline)
        .fileImporter(isPresented: $picking, allowedContentTypes: [.item, .folder], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): model.scan(urls, library: library)
            case .failure(let error): model.result = ImportSummary(skipped: [error.localizedDescription])
            }
        }
        .onDisappear { model.discard() }
        .alert("\(gameOpen ?? "The game") is open", isPresented: Binding(get: { gameOpen != nil }, set: { if !$0 { gameOpen = nil } })) {
            Button("OK") { gameOpen = nil }
        } message: {
            Text("Close the game first, then choose its save.")
        }
    }

    private var message: String {
        guard let summary = model.result else { return "" }
        if summary.isEmpty { return "No save files were found in what you picked." }
        return summary.message
    }

    @State private var gameOpen: String?

    private func choose(_ pending: SaveImport, useImported: Bool) {
        if !library.resolveImport(pending, useImported: useImported) { gameOpen = pending.title }
    }

    private var games: [Game] {
        library.games.filter { $0.sha1 != nil }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
    }

    /// Games a save of this size could belong to come first.
    private func games(for candidate: DeltaCandidate) -> [Game] {
        let likely = Set(DeltaSave.platforms(forSize: candidate.size))
        return games.filter { likely.contains($0.platform) } + games.filter { !likely.contains($0.platform) }
    }

    private func row(_ candidate: DeltaCandidate) -> some View {
        let game = candidate.gameID.flatMap { library.game(sha1: $0) }
        return HStack(alignment: .center, spacing: 12) {
            Button {
                model.setSelected(!candidate.selected, for: candidate.id)
            } label: {
                Image(systemName: candidate.selected ? "checkmark.circle.fill" : "circle")
                    .font(.title3)
                    .foregroundStyle(game == nil ? Color.secondary : Color.accentColor)
            }
            .buttonStyle(.plain)
            .disabled(game == nil)
            VStack(alignment: .leading, spacing: 2) {
                Text(game?.title ?? (candidate.isHashName ? "Unknown game" : candidate.name)).font(.body).lineLimit(2)
                Text(detail(candidate, game: game)).font(.caption).foregroundStyle(.secondary)
                if let note = candidate.note { Text(note).font(.caption).foregroundStyle(.orange) }
                if let game, !library.stateSlots(game).isEmpty, candidate.selected {
                    let count = library.stateSlots(game).count
                    Text("Its \(count) save \(count == 1 ? "state" : "states") and resume point will be cleared (copied to Sync Backups).")
                        .font(.caption).foregroundStyle(.orange)
                }
                if game != nil, library.hasSave(game!) {
                    Text("This game already has a save. You'll choose which to keep.").font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer(minLength: 0)
            Menu {
                Picker("Game", selection: Binding(get: { candidate.gameID ?? "" },
                                                  set: { model.setGame($0.isEmpty ? nil : $0, for: candidate.id) })) {
                    Text("No Game").tag("")
                    ForEach(games(for: candidate)) { game in Text("\(game.title) (\(game.platform.displayName))").tag(game.sha1 ?? "") }
                }
            } label: {
                Text(game == nil ? "Pick Game" : "Change").font(.subheadline)
            }
        }
    }

    private func detail(_ candidate: DeltaCandidate, game: Game?) -> String {
        var parts: [String] = []
        if let game { parts.append(game.platform.displayName) }
        parts.append(ByteCountFormatter.string(fromByteCount: Int64(candidate.size), countStyle: .file))
        if let date = candidate.modified { parts.append(date.formatted(date: .abbreviated, time: .omitted)) }
        if game == nil, candidate.size >= 262_144 { parts.append("looks like a DS save") }
        if game != nil, candidate.name != game?.title { parts.append(candidate.name) }
        if game == nil, candidate.isHashName { parts.append(candidate.name) }
        return parts.joined(separator: " · ")
    }

    private func step(_ number: String, _ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Text(number).font(.headline).foregroundStyle(.secondary)
            Text(text).font(.subheadline)
        }
    }
}
