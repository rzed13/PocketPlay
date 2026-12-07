// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var running: RunningGame
    @EnvironmentObject private var sync: SaveSyncManager
    @State private var showingImporter = false
    @State private var showingSettings = false
    @State private var importProblems: [String] = []
    @State private var playing: Game?
    @State private var renaming: Game?
    @State private var newTitle = ""
    @State private var filter: GamePlatform?
    @State private var artworkTarget: Game?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var artworkMessage: String?

    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16)]

    private var visibleGames: [Game] {
        library.games
            .filter { filter == nil || $0.platform == filter }
            .sorted { ($0.lastPlayed ?? $0.dateAdded) > ($1.lastPlayed ?? $1.dateAdded) }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.games.isEmpty {
                    emptyState
                } else {
                    ScrollView {
                        LazyVGrid(columns: columns, spacing: 16) {
                            ForEach(visibleGames) { game in
                                GameTile(game: game, artwork: library.artwork(for: game),
                                         revision: library.artworkRevision)
                                    .onTapGesture { playing = game }
                                    .contextMenu { menu(for: game) }
                            }
                        }
                        .padding()
                    }
                }
            }
            .navigationTitle("Library")
            .safeAreaInset(edge: .bottom) {
                if let current = running.current, running.isSuspended {
                    ResumeBar(game: current.game, artwork: library.artwork(for: current.game),
                              onResume: { playing = current.game },
                              onClose: { running.end() })
                        .padding(.horizontal)
                        .padding(.bottom, 8)
                }
            }
            .toolbar {
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showingSettings = true } label: { Image(systemName: "gearshape") }
                        .accessibilityLabel("Settings")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    Menu {
                        Picker("Show", selection: $filter) {
                            Text("All").tag(GamePlatform?.none)
                            ForEach(GamePlatform.allCases, id: \.self) { Text($0.displayName).tag(Optional($0)) }
                        }
                    } label: { Image(systemName: "line.3.horizontal.decrease.circle") }
                    Button { showingImporter = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Import games")
                }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: UTType.gameFiles,
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importProblems = library.importFiles(urls)
                case .failure(let error): importProblems = [error.localizedDescription]
                }
            }
            .alert("Some files weren't imported", isPresented: .constant(!importProblems.isEmpty)) {
                Button("OK") { importProblems = [] }
            } message: {
                Text(importProblems.joined(separator: "\n"))
            }
            .alert("Rename game", isPresented: .constant(renaming != nil)) {
                TextField("Title", text: $newTitle)
                Button("Save") {
                    if let game = renaming { library.rename(game, to: newTitle) }
                    renaming = nil
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .photosPicker(isPresented: Binding(get: { artworkTarget != nil },
                                               set: { if !$0 && pickedPhoto == nil { artworkTarget = nil } }),
                          selection: $pickedPhoto, matching: .images)
            .onChange(of: pickedPhoto) { item in
                guard let item, let game = artworkTarget else { return }
                Task {
                    if let data = try? await item.loadTransferable(type: Data.self) {
                        library.setCustomArtwork(data, for: game)
                    }
                    pickedPhoto = nil
                    artworkTarget = nil
                }
            }
            .alert(artworkMessage ?? "", isPresented: Binding(get: { artworkMessage != nil },
                                                              set: { if !$0 { artworkMessage = nil } })) {
                Button("OK") { artworkMessage = nil }
            }
            .sheet(isPresented: $showingSettings) {
                SettingsView()
                    .syncConflictPrompt(inSettings: true)
                    .environmentObject(library)
                    .environmentObject(running)
                    .environmentObject(sync)
            }
            .fullScreenCover(item: $playing) { game in
                GameView(game: game)
                    .environmentObject(library)
                    .environmentObject(running)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("No games yet").font(.title2.bold())
            Text("Import game files you own (.gb, .gbc, .gba) from the Files app.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Import Games") { showingImporter = true }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }

    @ViewBuilder
    private func menu(for game: Game) -> some View {
        Button { playing = game } label: { Label("Play", systemImage: "play.fill") }
        Button {
            newTitle = game.title
            renaming = game
        } label: { Label("Rename", systemImage: "pencil") }
        Button { artworkTarget = game } label: { Label("Choose Artwork…", systemImage: "photo") }
        Button {
            library.fetchArtwork(for: game) { found in
                artworkMessage = found ? "Found artwork for \(game.title)." : "No artwork found for \(game.title)."
            }
        } label: {
            Label("Find Artwork Online", systemImage: "arrow.down.circle")
        }
        if artwork(for: game) {
            Button { library.removeArtwork(for: game) } label: {
                Label("Remove Artwork", systemImage: "photo.badge.minus")
            }
        }
        Button(role: .destructive) {
            running.discard(gameID: game.id)
            library.delete(game)
        } label: {
            Label("Delete", systemImage: "trash")
        }
    }
}

private extension LibraryView {
    func artwork(for game: Game) -> Bool {
        FileManager.default.fileExists(atPath: library.artworkURL(for: game).path)
    }
}

private struct GameTile: View {
    let game: Game
    let artwork: UIImage?
    /// Changes when art is added or removed, so the tile redraws.
    let revision: Int

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let artwork {
                    // Just the cover, no coloured frame around it.
                    Image(uiImage: artwork)
                        .resizable()
                        .scaledToFit()
                        .clipShape(RoundedRectangle(cornerRadius: 8))
                } else {
                    RoundedRectangle(cornerRadius: 12)
                        .fill(tint.gradient)
                    Text(game.platform.displayName)
                        .font(.title.bold())
                        .foregroundStyle(.white.opacity(0.9))
                }
            }
            .aspectRatio(1, contentMode: .fit)
            .clipShape(RoundedRectangle(cornerRadius: 12))
            Text(game.title)
                .font(.headline)
                .lineLimit(2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
    }

    private var tint: Color {
        switch game.platform {
        case .gb: return .gray
        case .gbc: return .teal
        case .gba: return .indigo
        }
    }
}

/// Shown in the library while a game is paused behind it.
private struct ResumeBar: View {
    let game: Game
    let artwork: UIImage?
    let onResume: () -> Void
    let onClose: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            Group {
                if let artwork {
                    Image(uiImage: artwork).resizable().scaledToFit()
                } else {
                    Image(systemName: "gamecontroller.fill").foregroundStyle(.secondary)
                }
            }
            .frame(width: 44, height: 44)
            .background(artwork == nil ? Color.secondary.opacity(0.15) : .clear, in: RoundedRectangle(cornerRadius: 8))
            .clipShape(RoundedRectangle(cornerRadius: 6))

            VStack(alignment: .leading, spacing: 2) {
                Text("Paused").font(.caption).foregroundStyle(.secondary)
                Text(game.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            }
            Spacer(minLength: 8)
            Button(action: onResume) {
                Label("Resume", systemImage: "play.fill")
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                    .fixedSize()
            }
            .buttonStyle(.borderedProminent)
            Button(action: onClose) {
                Image(systemName: "xmark")
                    .font(.footnote.weight(.bold))
                    .frame(width: 28, height: 28)
            }
            .buttonStyle(.bordered)
            .buttonBorderShape(.capsule)
            .accessibilityLabel("Close \(game.title)")
        }
        .padding(10)
        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
        .shadow(color: .black.opacity(0.15), radius: 8, y: 2)
        .contentShape(Rectangle())
        .onTapGesture(perform: onResume)
    }
}
