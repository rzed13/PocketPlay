// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Save Sync: copying the games themselves between this person's devices.
struct GameSyncSection: View {
    @EnvironmentObject private var sync: SaveSyncManager

    var body: some View {
        Section {
            Toggle("Sync Games", isOn: $sync.syncGames)
            if sync.syncGames {
                Toggle("Use Mobile Data for Games", isOn: $sync.useMobileDataForGames)
            }
            NavigationLink("Games in the Cloud") { CloudGamesView() }
        } header: {
            Text("Games")
        } footer: {
            Text("Copies your game files to \(sync.service.title) and onto your other devices, so a game added on one appears on all of them with its saves. A game you delete here stays in the cloud and on your other devices, and isn't downloaded here again unless you ask for it in Games in the Cloud. Game files can be large, so they wait for Wi-Fi unless Use Mobile Data is on.")
        }
    }
}

/// The game being sent or fetched, for Save Sync's status area.
struct GameTransferStatus: View {
    @EnvironmentObject private var sync: SaveSyncManager

    var body: some View {
        if let transfer = sync.gameTransfer {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(transfer.direction == .sending ? "Sending" : "Receiving") game \(transfer.index) of \(transfer.count): \(transfer.title)")
                    .font(.footnote)
                ProgressView(value: Double(transfer.bytes), total: Double(max(transfer.total, 1)))
                Text("\(Self.bytes(transfer.bytes)) of \(Self.bytes(transfer.total))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
    }

    static func bytes(_ count: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: count, countStyle: .file)
    }
}

/// Settings › Save Sync › Games in the Cloud.
struct CloudGamesView: View {
    @EnvironmentObject private var sync: SaveSyncManager
    @EnvironmentObject private var library: GameLibrary
    @State private var removing: CloudGame?
    @State private var loading = true

    private var available: [CloudGame] { sync.cloudGames?.available ?? [] }
    private var removed: [CloudGame] {
        let here = Set(library.games.compactMap(\.romChecksum))
        return (sync.cloudGames?.games ?? []).filter { $0.removedAt != nil && here.contains($0.romChecksum) }
    }

    var body: some View {
        List {
            if loading && sync.cloudGames == nil {
                HStack { ProgressView(); Text("Reading the list…").foregroundStyle(.secondary) }
            } else if available.isEmpty {
                Text("No games in the cloud yet.").foregroundStyle(.secondary)
            }
            if !available.isEmpty {
                Section {
                    ForEach(available) { game in row(game) }
                } footer: {
                    Text("Games you deleted on this device aren't downloaded again unless you tap Download. Removing a game from the cloud leaves it on every device that has it.")
                }
            }
            if !removed.isEmpty {
                Section {
                    ForEach(removed) { game in
                        LabeledContent(game.title) {
                            Button("Send Again") { Task { await sync.sendAgain(game, library: library) } }
                                .disabled(sync.isChangingCloudGames)
                        }
                    }
                } header: {
                    Text("Removed from the Cloud")
                } footer: {
                    Text("On this device but taken out of the cloud, so they aren't sent.")
                }
            }
            if let message = sync.lastMessage, !loading {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            GameTransferStatus()
        }
        .navigationTitle("Games in the Cloud")
        .task {
            await sync.refreshCloudGames(library: library)
            loading = false
        }
        .refreshable { await sync.refreshCloudGames(library: library) }
        .confirmationDialog(removing.map { "Remove \($0.title) from the cloud?" } ?? "",
                            isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
                            titleVisibility: .visible, presenting: removing) { game in
            Button("Remove from Cloud", role: .destructive) {
                Task { await sync.removeFromCloud(game, library: library) }
            }
            Button("Cancel", role: .cancel) {}
        } message: { _ in
            Text("Devices that already have it keep it, with its saves. It goes to \(sync.service.title)'s Recently Deleted or bin.")
        }
    }

    private func isHere(_ game: CloudGame) -> Bool {
        library.games.contains { $0.romChecksum == game.romChecksum }
    }

    @ViewBuilder
    private func row(_ game: CloudGame) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(game.title)
                Text("\(game.platform.displayName) · \(GameTransferStatus.bytes(game.size)) · from \(game.uploadedBy)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if isHere(game) {
                Text("On This Device").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Download") { Task { await sync.download(game, library: library) } }
                    .buttonStyle(.borderless)
                    .disabled(sync.isChangingCloudGames || sync.isSyncing)
            }
        }
        .swipeActions {
            Button("Remove", role: .destructive) { removing = game }
        }
        .contextMenu {
            Button("Remove from Cloud", role: .destructive) { removing = game }
        }
    }
}
