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
            Text("Copies your game files to \(sync.service.title) and onto your other devices, so a game added on one appears on all of them with its saves. A game is the same game everywhere whatever its file is called. Deleting a game deletes it on all your devices; the cloud keeps it for 30 days in Games in the Cloud › Recently Deleted. Game files can be large, so they wait for Wi-Fi unless Use Mobile Data is on.")
        }
    }
}

/// The game being sent or fetched, for Save Sync's status area.
struct GameTransferStatus: View {
    @EnvironmentObject private var sync: SaveSyncManager

    var body: some View {
        if let transfer = sync.gameTransfer {
            VStack(alignment: .leading, spacing: 4) {
                Text("\(transfer.direction == .sending ? "Sending" : "Receiving") \(transfer.title)")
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
    @EnvironmentObject private var running: RunningGame
    @State private var loading = true

    private var available: [RemoteRecord] { (sync.cloudGames ?? []).filter { $0.deletedAt == nil } }
    private var deleted: [RemoteRecord] {
        (sync.cloudGames ?? []).filter {
            guard let when = $0.deletedAt else { return false }
            return Date().timeIntervalSince(when) < PendingDeletions.lifetime && !$0.files.isEmpty
        }
    }

    var body: some View {
        List {
            if loading && sync.cloudGames == nil {
                HStack { ProgressView(); Text("Reading the list…").foregroundStyle(.secondary) }
            } else if available.isEmpty && deleted.isEmpty {
                Text("No games in the cloud yet.").foregroundStyle(.secondary)
            }
            if !available.isEmpty {
                Section {
                    ForEach(available, id: \.key) { row($0) }
                } footer: {
                    Text(sync.syncGames ? "New games come to this device on their own, on Wi-Fi unless mobile data is allowed."
                         : "Sync Games is off: tap Download for a game you want here.")
                }
            }
            if !deleted.isEmpty {
                Section {
                    ForEach(deleted, id: \.key) { record in
                        LabeledContent(record.metadata["title"] ?? "Game") {
                            Button("Restore") { Task { await sync.restore(record, library: library, running: running) } }
                                .disabled(sync.isChangingCloudGames)
                        }
                    }
                } header: {
                    Text("Recently Deleted")
                } footer: {
                    Text("Deleted on one of your devices. Restoring brings the game back on all of them, with its save and states. Kept for 30 days.")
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
    }

    @ViewBuilder
    private func row(_ record: RemoteRecord) -> some View {
        HStack {
            VStack(alignment: .leading, spacing: 2) {
                Text(record.metadata["title"] ?? "Game")
                let platform = record.metadata["platform"].flatMap(GamePlatform.init(rawValue:))?.displayName ?? ""
                Text("\(platform) · \(GameTransferStatus.bytes(record.files["rom"]?.size ?? 0)) · from \(record.device)")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if library.game(sha1: record.key.identifier) != nil {
                Text("On This Device").font(.caption).foregroundStyle(.secondary)
            } else {
                Button("Download") { Task { await sync.download(record, library: library) } }
                    .buttonStyle(.borderless)
                    .disabled(sync.isChangingCloudGames || sync.isSyncing)
            }
        }
    }
}
