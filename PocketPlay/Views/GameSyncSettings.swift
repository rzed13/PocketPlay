// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Save Sync: the game files (ROMs) themselves. Sync only ever handles
/// saves and states of games on this device; ROMs come down from the ROMs screen.
struct GameSyncSection: View {
    @EnvironmentObject private var sync: SaveSyncManager

    var body: some View {
        Section {
            Toggle("Upload ROMs to Cloud", isOn: $sync.syncGames)
            if sync.syncGames {
                Toggle("Use Mobile Data for ROMs", isOn: $sync.useMobileDataForGames)
            }
            NavigationLink("ROMs") { CloudGamesView() }
        } header: {
            Text("ROMs")
        } footer: {
            Text("Sync handles saves and states only, for the games on this device, so nothing else takes up space here. Upload ROMs to Cloud copies this device's games to \(sync.service.title); get them on another device from ROMs, one at a time or with Download All, and their saves come with them. Deleting a game deletes it on all your devices; ROMs › Recently Deleted keeps it for 30 days.")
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
    @State private var confirmingDownloadAll = false

    /// In the cloud, not deleted, and not on this device.
    private var missing: [RemoteRecord] { available.filter { library.game(sha1: $0.key.identifier) == nil } }
    private var missingSize: Int64 { missing.reduce(0) { $0 + ($1.files["rom"]?.size ?? 0) } }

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
            if !missing.isEmpty {
                Section {
                    Button {
                        confirmingDownloadAll = true
                    } label: {
                        HStack {
                            Text("Download All (\(missing.count))")
                            Spacer()
                            if sync.isChangingCloudGames, let progress = sync.setupProgress {
                                Text("\(progress.done) of \(progress.total)").foregroundStyle(.secondary)
                            }
                        }
                    }
                    .disabled(sync.isChangingCloudGames || sync.isSyncing)
                } footer: {
                    Text("Every game in the cloud that isn't on this device, \(GameTransferStatus.bytes(missingSize)) in all, with its save and states.")
                }
            }
            if !available.isEmpty {
                Section {
                    ForEach(available, id: \.key) { row($0) }
                } footer: {
                    Text("Only the games you download come to this device, with their saves and states.")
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
            let deletedSaves = Dictionary(grouping: sync.deletedSaves) { "\($0.key.gameID)-\($0.key.kind.rawValue)" }
            if !deletedSaves.isEmpty {
                Section {
                    ForEach(deletedSaves.keys.sorted(), id: \.self) { group in
                        let records = deletedSaves[group]!
                        let first = records[0]
                        let title = library.game(sha1: first.key.gameID)?.title ?? "A game not on this device"
                        LabeledContent {
                            Button("Restore") {
                                Task { await sync.restore(first.key.kind, of: first.key.gameID, library: library, running: running) }
                            }
                            .disabled(sync.isChangingCloudGames)
                        } label: {
                            Text(title)
                            Text(first.key.kind == .save ? "Save" : "\(records.count) save state\(records.count == 1 ? "" : "s")")
                        }
                    }
                } header: {
                    Text("Recently Deleted Saves")
                } footer: {
                    Text("Restoring brings it back on all your devices, replacing nothing: if the game has a save again since, you choose which to keep.")
                }
            }
            if let message = sync.lastMessage, !loading {
                Section { Text(message).font(.footnote).foregroundStyle(.secondary) }
            }
            GameTransferStatus()
        }
        .navigationTitle("ROMs")
        .confirmationDialog("Download \(missing.count) game\(missing.count == 1 ? "" : "s"), \(GameTransferStatus.bytes(missingSize))?",
                            isPresented: $confirmingDownloadAll, titleVisibility: .visible) {
            if sync.onMobileData && !sync.useMobileDataForGames {
                Button("Download on Mobile Data") { downloadAll(mobileData: true) }
            } else {
                Button("Download") { downloadAll(mobileData: false) }
            }
            Button("Cancel", role: .cancel) {}
        } message: {
            let free = SyncEngine.deviceFreeSpace().map { GameTransferStatus.bytes($0) } ?? "unknown"
            Text("Free space on this device: \(free). At least 1 GB is always left free."
                 + (sync.onMobileData && !sync.useMobileDataForGames ? " You're on mobile data; on Wi-Fi this needs no confirming." : ""))
        }
        .task {
            await sync.refreshCloudGames(library: library)
            loading = false
        }
        .refreshable { await sync.refreshCloudGames(library: library) }
    }

    private func downloadAll(mobileData: Bool) {
        let records = missing
        Task {
            await sync.downloadAll(records, useMobileData: mobileData, library: library)
            await sync.refreshCloudGames(library: library)
        }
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
                    .accessibilityLabel("Download \(record.metadata["title"] ?? "game")")
                    .disabled(sync.isChangingCloudGames || sync.isSyncing)
            }
        }
    }
}
