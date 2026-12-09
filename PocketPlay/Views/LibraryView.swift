// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

struct LibraryView: View {
    @EnvironmentObject fileprivate var library: GameLibrary
    @EnvironmentObject fileprivate var running: RunningGame
    @EnvironmentObject fileprivate var sync: SaveSyncManager
    @State private var showingImporter = false
    @State private var showingSettings = false
    @State private var importSummary: ImportSummary?
    @State fileprivate var playing: Game?
    /// A conflicted game tapped to play: asks which copy to keep first.
    @State private var choosingCopy: Game?
    /// Choosing a copy didn't work: why, and the game, to play anyway or not.
    @State private var choiceFailed: (game: Game, message: String)?
    /// Dropped saves the player put off choosing for until next launch.
    @State private var postponedImports: Set<String> = []
    fileprivate var nextImport: SaveImport? { library.pendingSaveImports.first { !postponedImports.contains($0.id) } }
    /// Saves matching no game that the player put off assigning until next launch.
    @State fileprivate var postponedUnmatched: Set<URL> = []
    fileprivate var nextUnmatched: URL? { library.unmatchedSaves.first { !postponedUnmatched.contains($0) } }
    enum SaveKind { case save, states }
    /// A game whose save or save states the player asked to delete, waiting for them to confirm.
    @State fileprivate var deletingSaves: (game: Game, kind: SaveKind)?

    /// A game with no save here, waiting for the cloud's before it starts.
    @State private var waitingForSave: Game?
    @State private var showSaveWait = false
    /// Waiting for the sync started on opening the app ("Syncing save…") rather than fetching a missing save.
    @State private var waitingForSync = false
    /// The wait has gone on a while: offer to play now.
    @State private var saveWaitIsSlow = false
    /// Shown for a few seconds over a game started with no network.
    @State private var showOfflineNote = false
    /// The cloud couldn't be checked before a game started: why, and the game.
    @State private var prepareWarning: (game: Game, message: String)?
    @State private var renaming: Game?
    @State private var newTitle = ""
    @AppStorage(LibraryPage.storageKey) private var storedPage = LibraryPage.recent.rawValue
    @AppStorage(LibraryPage.showRecentKey) private var showRecent = true
    @AppStorage(LibraryPage.showFavoritesKey) private var showFavorites = true
    @State private var search = ""
    /// Bumped when a page's sort changes, so the page redraws.
    @State private var sortRevision = 0
    @State private var showingInfo: Game?
    /// Link Cable: the GBA or Game Boy game whose player 2 is being chosen, then the pair playing.
    @State private var linkSource: Game?
    @State private var linking: LinkPair?
    /// Link Cable › With a Nearby Phone: this phone's game.
    @State private var nearbyGame: Game?
    @State private var showingSoundtracks = false
    /// Browsing with a game controller: the tile it has highlighted.
    @StateObject private var gamepad = LibraryGamepad()
    @State private var highlighted: UUID?
    @State private var gridWidth: CGFloat = 0
    @State private var artworkTarget: Game?
    @State private var pickedPhoto: PhotosPickerItem?
    @State private var artworkMessage: String?

    // Top-aligned, so a one-line title doesn't push its cover below the one beside it.
    private let columns = [GridItem(.adaptive(minimum: 150), spacing: 16, alignment: .top)]

    private var favorites: Set<UUID> { library.favoriteIDs }

    private var pages: [LibraryPage] {
        LibraryPage.pages(for: library.games, favorites: favorites, showRecent: showRecent, showFavorites: showFavorites)
    }

    /// The page on screen; a page that's gone (no games, or turned off) falls back to the first.
    private var page: Binding<LibraryPage> {
        Binding(get: { LibraryPage.resolve(storedPage, pages: pages) },
                set: { storedPage = $0.rawValue })
    }

    private func sortBinding(_ page: LibraryPage) -> Binding<LibrarySort> {
        Binding(get: { _ = sortRevision; return page.sort() },
                set: { page.choose($0); sortRevision += 1 })
    }

    /// The games on the page on screen, in its order.
    private var gamesOnScreen: [Game] {
        let page = self.page.wrappedValue
        return page.games(from: library.games, favorites: favorites, search: search,
                          sort: sortBinding(page).wrappedValue, reversed: isReversed(page))
    }

    /// Nothing covers the library, so a controller browses it.
    private var libraryInFront: Bool {
        playing == nil && linking == nil && nearbyGame == nil && linkSource == nil && !showingSoundtracks && !showingSettings && showingInfo == nil && !showingImporter && renaming == nil
    }

    private func handle(_ command: LibraryCommand) {
        let games = gamesOnScreen
        let index = highlighted.flatMap { id in games.firstIndex { $0.id == id } }
        switch command {
        case .move(let dx, let dy):
            if let next = LibraryGrid.move(from: index, dx: dx, dy: dy, count: games.count,
                                           columns: LibraryGrid.columns(width: gridWidth)) {
                highlighted = games[next].id
            }
        case .play:
            if let index { open(games[index]) } else { highlighted = games.first?.id }
        case .back:
            if !search.isEmpty { search = "" } else { highlighted = nil }
        case .favorite:
            if let index {
                library.setFavorite(games[index], !library.isFavorite(games[index]))
                syncNow()
            }
        case .info:
            if let index { showingInfo = games[index] }
        case .page(let step):
            let pages = self.pages
            if let at = pages.firstIndex(of: page.wrappedValue) {
                let next = min(max(at + step, 0), pages.count - 1)
                withAnimation { page.wrappedValue = pages[next] }
                highlighted = nil
            }
        }
    }

    private func isReversed(_ page: LibraryPage) -> Bool {
        _ = sortRevision
        return page.isReversed()
    }

    /// Sort By: the chosen order has a tick and an arrow; choosing it again turns it around.
    @ViewBuilder private func sortMenu(_ page: LibraryPage) -> some View {
        let current = sortBinding(page).wrappedValue
        let reversed = isReversed(page)
        Section("Sort By") {
            ForEach(LibrarySort.allCases) { sort in
                Button {
                    sortBinding(page).wrappedValue = sort
                } label: {
                    if sort == current {
                        let direction = reversed ? sort.reversedDirection : sort.usualDirection
                        Label("\(sort.title), \(direction.label)", systemImage: direction.arrow)
                    } else {
                        Text(sort.title)
                    }
                }
            }
        }
    }

    var body: some View {
        NavigationStack {
            Group {
                if library.games.isEmpty {
                    emptyState
                } else {
                    // Swipe sideways between All, Favorites and one page per console, like the Home Screen.
                    let favorites = self.favorites
                    TabView(selection: page) {
                        ForEach(pages, id: \.self) { page in
                            grid(page.games(from: library.games, favorites: favorites, search: search,
                                            sort: sortBinding(page).wrappedValue, reversed: isReversed(page)),
                                 searching: !search.isEmpty)
                                .tag(page)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .overlay(alignment: .bottom) {
                        if pages.count > 1 {
                            LibraryPageDots(pages: pages, selection: page)
                                .padding(.bottom, 6)
                        }
                    }
                }
            }
            .navigationTitle(library.games.isEmpty ? "Library" : page.wrappedValue.title)
            .background(GeometryReader { proxy in
                Color.clear
                    .onAppear { gridWidth = proxy.size.width }
                    .onChange(of: proxy.size.width) { gridWidth = $0 }
            })
            .onAppear {
                gamepad.onCommand = { handle($0) }
                gamepad.isActive = libraryInFront
            }
            .onChange(of: libraryInFront) { gamepad.isActive = $0 }
            // A game asked for by Shortcuts or Siri.
            .onReceive(ShortcutLaunch.shared.$pending) { id in
                guard let id, let game = library.games.first(where: { $0.id == id }) else { return }
                ShortcutLaunch.shared.pending = nil
                guard playing?.id != id else { return }
                if playing != nil {
                    playing = nil
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { open(game) }
                } else {
                    open(game)
                }
            }
            .onChange(of: gamepad.connected) { if !$0 { highlighted = nil } }
            .searchable(text: $search, prompt: "Search \(library.games.isEmpty ? "Library" : page.wrappedValue.title)")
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
                ToolbarItem(placement: .navigationBarLeading) {
                    Button { showingSoundtracks = true } label: { Image(systemName: "music.note") }
                        .accessibilityLabel("Soundtracks")
                }
                ToolbarItemGroup(placement: .navigationBarTrailing) {
                    if !library.games.isEmpty {
                        Menu {
                            sortMenu(page.wrappedValue)
                        } label: {
                            Image(systemName: "arrow.up.arrow.down")
                        }
                        .accessibilityLabel("Sort")
                    }
                    Button { showingImporter = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Import games")
                }
            }
            .fileImporter(isPresented: $showingImporter, allowedContentTypes: UTType.importable,
                          allowsMultipleSelection: true) { result in
                switch result {
                case .success(let urls): importSummary = library.importItems(urls)
                case .failure(let error): importSummary = ImportSummary(skipped: [error.localizedDescription])
                }
            }
            .alert(importSummary?.title ?? "", isPresented: Binding(get: { importSummary != nil },
                                                                     set: { if !$0 { importSummary = nil } })) {
                Button("OK") { importSummary = nil }
            } message: {
                Text(importSummary?.message ?? "")
            }
            .sheet(item: $showingInfo) { game in
                GameInfoView(game: game).environmentObject(library)
            }
            .alert("Rename game", isPresented: .constant(renaming != nil)) {
                TextField("Title", text: $newTitle)
                Button("Save") {
                    if let game = renaming {
                        library.rename(game, to: newTitle)
                        syncNow()
                    }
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
            .whatsNewAfterUpdate()
            .sheet(isPresented: $showingSettings) {
                SettingsView()
                    .environmentObject(library)
                    .environmentObject(running)
                    .environmentObject(sync)
            }
            .confirmationDialog(choosingCopy.map { "Which copy of \($0.title)?" } ?? "",
                                isPresented: Binding(get: { choosingCopy != nil }, set: { if !$0 { choosingCopy = nil } }),
                                titleVisibility: .visible, presenting: choosingCopy) { game in
                if let conflict = sync.conflict(for: game, in: library) {
                    Button("This iPhone — saved \(SaveSyncView.savedFormatter.string(from: conflict.localSavedAt))") {
                        choose(.keepLocal, conflict, game)
                    }
                    Button("\(conflict.cloudDevice) — saved \(SaveSyncView.savedFormatter.string(from: conflict.cloudSavedAt))") {
                        choose(.keepCloud, conflict, game)
                    }
                }
                Button("Cancel", role: .cancel) {}
            } message: { game in
                Text("\(game.title) was played on this iPhone and on another device since they last synced. Its save, resume point and save states stay together; the copy you don't pick is kept, in Saves > Sync Backups or the cloud's history.")
            }
            .alert("Couldn't use that copy", isPresented: Binding(get: { choiceFailed != nil },
                                                                 set: { if !$0 { choiceFailed = nil } }),
                   presenting: choiceFailed) { failed in
                Button("Play This iPhone's Copy") { playing = failed.game }
                Button("Cancel", role: .cancel) {}
            } message: { failed in
                Text(failed.message + " It's still marked Conflicted, so you can choose again later.")
            }
            .alert("Couldn't get your save", isPresented: Binding(get: { prepareWarning != nil },
                                                            set: { if !$0 { prepareWarning = nil } }),
                   presenting: prepareWarning) { warning in
                Button("Play Without It") { playing = warning.game }
                Button("Cancel", role: .cancel) {}
            } message: { warning in
                Text(warning.message)
            }
            .confirmationDialog(nextImport.map { "Use the save you added for \($0.title)?" } ?? "",
                                isPresented: Binding(get: { nextImport != nil && playing == nil },
                                                     set: { _ in }),
                                titleVisibility: .visible, presenting: nextImport) { pending in
                Button("Use \(pending.droppedName)") { library.resolveImport(pending, useImported: true) }
                Button("Keep the Current Save") { library.resolveImport(pending, useImported: false) }
                Button("Decide Later", role: .cancel) { postponedImports.insert(pending.id) }
            } message: { pending in
                Text("\(pending.droppedName) was added in the Files app, and \(pending.title) already has a different save. The one you don't use is kept in Saves > Sync Backups.")
            }
            .modifier(SaveDialogs(view: self))
            .overlay {
                if showSaveWait, let game = waitingForSave {
                    VStack(spacing: 14) {
                        ProgressView(waitingForSync ? "Syncing save…" : "Getting your save…")
                        if saveWaitIsSlow {
                            Text("This is taking a while.").font(.footnote).foregroundStyle(.secondary)
                            HStack(spacing: 20) {
                                Button("Play Now") { stopWaiting(); playing = game }
                                Button("Keep Waiting") { saveWaitIsSlow = false }
                            }
                            .font(.footnote.weight(.semibold))
                        }
                        Button("Cancel", role: .cancel) { stopWaiting() }
                            .font(.footnote)
                    }
                    .padding(20)
                    .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                } else if sync.isResolving {
                    ProgressView("Getting your saves…")
                        .padding(20)
                        .background(.regularMaterial, in: RoundedRectangle(cornerRadius: 16))
                }
            }
            .sheet(isPresented: $showingSoundtracks) {
                SoundtrackListView(documents: library.documents)
            }
            .sheet(item: $linkSource) { first in
                LinkCablePicker(first: first, games: library.games.filter { LinkCable.canLink(first, $0) }
                                    .sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }) { second in
                    linkSource = nil
                    // A game waiting in the background is ended first: both players need the emulator.
                    running.end {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { linking = LinkPair(first: first, second: second) }
                    }
                } onNearby: {
                    linkSource = nil
                    running.end {
                        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { nearbyGame = first }
                    }
                }
            }
            .fullScreenCover(item: $nearbyGame) { game in
                NearbyLinkView(game: game).environmentObject(library)
            }
            .fullScreenCover(item: $linking) { pair in
                LinkPlayView(pair: pair).environmentObject(library)
            }
            .fullScreenCover(item: $playing) { game in
                GameView(game: game)
                    .environmentObject(library)
                    .environmentObject(running)
                    .overlay(alignment: .top) {
                        if showOfflineNote {
                            Label("Offline, will sync later", systemImage: "icloud.slash")
                                .font(.footnote.weight(.semibold))
                                .padding(.horizontal, 14)
                                .padding(.vertical, 8)
                                .background(.regularMaterial, in: Capsule())
                                .padding(.top, 12)
                                .allowsHitTesting(false)
                                .transition(.opacity)
                                .task {
                                    try? await Task.sleep(nanoseconds: 3_000_000_000)
                                    withAnimation(.easeOut(duration: 0.6)) { showOfflineNote = false }
                                }
                        }
                    }
            }
        }
    }

    private func grid(_ games: [Game], searching: Bool) -> some View {
        ScrollViewReader { proxy in
        ScrollView {
            if games.isEmpty && searching {
                Text("No games match \u{201C}\(search)\u{201D}.")
                    .foregroundStyle(.secondary)
                    .padding(.top, 40)
            }
            LazyVGrid(columns: columns, spacing: 16) {
                ForEach(games) { game in
                    GameTile(game: game, artwork: library.artwork(for: game),
                             revision: library.artworkRevision,
                             conflicted: sync.isConflicted(game, in: library),
                             favorite: library.isFavorite(game),
                             highlighted: gamepad.connected && highlighted == game.id)
                        .id(game.id)
                        .onTapGesture { open(game) }
                        .contextMenu { menu(for: game) }
                }
            }
            .padding()
            .padding(.bottom, 48)   // clear of the page dots
        }
        .onChange(of: highlighted) { id in
            guard let id, games.contains(where: { $0.id == id }) else { return }
            withAnimation(.easeOut(duration: 0.2)) { proxy.scrollTo(id, anchor: .center) }
        }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 16) {
            Image(systemName: "square.and.arrow.down.on.square")
                .font(.system(size: 56))
                .foregroundStyle(.secondary)
            Text("No games yet").font(.title2.bold())
            Text("Import game files you own (.gb, .gbc, .gba, .sfc, .smc, .nds, .3ds, .cia) from the Files app: one at a time, whole folders, or .zip and .7z archives.")
                .multilineTextAlignment(.center)
                .foregroundStyle(.secondary)
            Button("Import Games") { showingImporter = true }
                .buttonStyle(.borderedProminent)
        }
        .padding(32)
    }

    /// Plays a game, first asking which copy to keep if its saves are conflicted.
    /// The game's newest save is fetched first (so it never starts on an old or blank one).
    private func open(_ game: Game) {
        // A game's sound and a soundtrack would play over each other.
        SoundtrackPlayer.shared.stop()
        // A sync started on opening the app is still running: the game waits for
        // it ("Syncing save…"), so it starts from the newest save, not an older one.
        if running.current?.game.id != game.id, sync.shouldWaitForSync {
            waitingForSave = game
            waitingForSync = true
            showWait(for: game)
            Task {
                await sync.waitForBackgroundSync()
                guard waitingForSave?.id == game.id, waitingForSync else { return }
                stopWaiting()
                start(game)
            }
            return
        }
        start(game)
    }

    /// "Syncing save…" / "Getting your save…" if it takes a moment, and after 8
    /// seconds the choice to play now.
    private func showWait(for game: Game) {
        saveWaitIsSlow = false
        Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            if waitingForSave?.id == game.id { showSaveWait = true }
            try? await Task.sleep(nanoseconds: 7_700_000_000)
            if waitingForSave?.id == game.id { saveWaitIsSlow = true }
        }
    }

    private func start(_ game: Game) {
        if sync.conflict(for: game, in: library) != nil {
            choosingCopy = game
            return
        }
        // Games start at once. Only one with no save here waits for the cloud's.
        guard running.current?.game.id != game.id, sync.needsSaveFirst(game, library: library) else {
            playing = game
            return
        }
        waitingForSave = game
        showWait(for: game)
        Task {
            let outcome = await sync.prepare(game, library: library)
            // The player chose to play without it meanwhile.
            guard waitingForSave?.id == game.id else { return }
            stopWaiting()
            if sync.conflict(for: game, in: library) != nil {
                choosingCopy = game
            } else if case .warning(let message) = outcome {
                prepareWarning = (game, message)
            } else {
                showOfflineNote = outcome == .offline
                playing = game
            }
        }
    }

    private func stopWaiting() {
        waitingForSave = nil
        waitingForSync = false
        showSaveWait = false
        saveWaitIsSlow = false
    }

    /// Keeps the chosen copy (the other goes to Sync Backups), then starts the game.
    private func choose(_ choice: SyncEngine.Choice, _ conflict: GameConflict, _ game: Game) {
        Task {
            await sync.resolve(conflict, keeping: choice, library: library, running: running)
            if sync.isConflicted(game, in: library) {
                choiceFailed = (game, sync.lastMessage ?? "Sync didn't finish.")
            } else {
                playing = game
            }
        }
    }

    /// Sends a change made here (a delete, a rename) without waiting for the next sync.
    fileprivate func syncNow() {
        Task { await sync.sync(library: library, running: running) }
    }

    @ViewBuilder
    private func menu(for game: Game) -> some View {
        Button { open(game) } label: { Label("Play", systemImage: "play.fill") }
        let favorite = library.isFavorite(game)
        Button { library.setFavorite(game, !favorite); syncNow() } label: {
            Label(favorite ? "Remove from Favorites" : "Add to Favorites", systemImage: favorite ? "star.slash" : "star")
        }
        Button { showingInfo = game } label: { Label("Game Settings", systemImage: "slider.horizontal.3") }
        if LinkCable.Family(game.platform) != nil {
            Button { linkSource = game } label: { Label("Link Cable…", systemImage: "cable.connector") }
        }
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
        if library.hasSave(game) {
            Button(role: .destructive) { deletingSaves = (game, .save) } label: {
                Label("Delete Save…", systemImage: "externaldrive.badge.minus")
            }
        }
        if !library.stateSlots(game).isEmpty {
            Button(role: .destructive) { deletingSaves = (game, .states) } label: {
                Label("Delete All Save States…", systemImage: "square.stack.3d.down.forward")
            }
        }
        Button(role: .destructive) {
            running.discard(gameID: game.id)
            library.delete(game)
            syncNow()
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

/// A game's cover filling a square, cropped evenly where its shape differs (DS and 3DS
/// boxes are taller than they are wide, cartridge boxes about square), so every tile in the
/// library is the same size whatever the console.
struct CoverArt: View {
    let image: UIImage

    var body: some View {
        Color.clear
            .aspectRatio(1, contentMode: .fit)
            .overlay(Image(uiImage: image).resizable().scaledToFill())
            .clipped()
    }
}

private struct GameTile: View {
    let game: Game
    let artwork: UIImage?
    /// Changes when art is added or removed, so the tile redraws.
    let revision: Int
    /// Its saves changed here and on another device; chosen in Settings › Save Sync.
    let conflicted: Bool
    let favorite: Bool
    /// The tile a game controller is on.
    var highlighted = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            ZStack {
                if let artwork {
                    // Just the cover, filling the same square as every other tile.
                    CoverArt(image: artwork)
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
            .overlay {
                if highlighted {
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(Color.accentColor, lineWidth: 4)
                        .padding(-5)
                }
            }
            .scaleEffect(highlighted ? 1.04 : 1)
            .animation(.easeOut(duration: 0.15), value: highlighted)
            .overlay(alignment: .topLeading) {
                if conflicted {
                    Label("Conflicted", systemImage: "exclamationmark.triangle.fill")
                        .font(.caption2.bold())
                        .foregroundStyle(.white)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 4)
                        .background(.orange, in: Capsule())
                        .padding(6)
                        .accessibilityLabel("Sync conflict: choose a copy in Settings, Save Sync")
                }
            }
            .overlay(alignment: .topTrailing) {
                if favorite {
                    Image(systemName: "star.fill")
                        .font(.caption.bold())
                        .foregroundStyle(.yellow)
                        .padding(5)
                        .background(.black.opacity(0.35), in: Circle())
                        .padding(6)
                        .accessibilityLabel("Favorite")
                }
            }
            Text(game.title)
                .font(.headline)
                .lineLimit(2)
        }
        .contentShape(Rectangle())
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isButton)
        .accessibilityAddTraits(highlighted ? .isSelected : [])
    }

    private var tint: Color {
        switch game.platform {
        case .gb: return .gray
        case .gbc: return .teal
        case .gba: return .indigo
        case .snes: return .purple
        case .nds: return .blue
        case .n3ds: return .cyan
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
                    CoverArt(image: artwork)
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

/// The library's dialogs about saves: deleting one, and a dropped save that matches no game.
private struct SaveDialogs: ViewModifier {
    let view: LibraryView

    func body(content: Content) -> some View {
        content
            .confirmationDialog(view.deletingSaves.map { $0.kind == .save ? "Delete the save for \($0.game.title)?"
                                                                      : "Delete all save states for \($0.game.title)?" } ?? "",
                                isPresented: Binding(get: { view.deletingSaves != nil }, set: { if !$0 { view.deletingSaves = nil } }),
                                titleVisibility: .visible) {
                Button("Delete", role: .destructive) {
                    guard let target = view.deletingSaves else { return }
                    view.running.discard(gameID: target.game.id)
                    if target.kind == .save { view.library.deleteSave(of: target.game) } else { view.library.deleteStates(of: target.game) }
                    view.syncNow()
                    view.deletingSaves = nil
                }
                Button("Cancel", role: .cancel) { view.deletingSaves = nil }
            } message: {
                Text("The game starts from the beginning next time. A copy is kept in Saves > Sync Backups. With sync on, it's deleted on your other devices too, and Save Sync › ROMs › Recently Deleted can bring it back for 30 days.")
            }
            .sheet(isPresented: Binding(get: { view.nextUnmatched != nil && view.playing == nil && view.nextImport == nil },
                                        set: { if !$0, let url = view.nextUnmatched { view.postponedUnmatched.insert(url) } })) {
                if let url = view.nextUnmatched {
                    NavigationStack {
                        List {
                            Section {
                                ForEach(view.library.games.filter { $0.sha1 != nil }.sorted { $0.title < $1.title }) { game in
                                    Button(game.title) {
                                        view.postponedUnmatched.insert(url)
                                        view.library.assignSave(url, to: game)
                                    }
                                }
                            } header: {
                                Text("\(url.lastPathComponent) was added in the Files app, and its name doesn't match a game. Which game is it for?")
                                    .textCase(nil)
                            } footer: {
                                Text("If the game already has a different save, you'll choose which to keep; the other goes to Saves > Sync Backups.")
                            }
                        }
                        .navigationTitle("Save Added")
                        .navigationBarTitleDisplayMode(.inline)
                        .toolbar {
                            ToolbarItem(placement: .cancellationAction) {
                                Button("Not Now") { view.postponedUnmatched.insert(url) }
                            }
                        }
                    }
                }
            }
    }
}
