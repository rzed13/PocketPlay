// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import SwiftUI

/// Asks "iPhone or Cloud?" for each save that changed in both places, one at a time.
/// Attached to the library and to the Settings sheet; whichever is on top asks.
struct SyncConflictPrompt: ViewModifier {
    /// True for the copy on the Settings sheet, which covers the library while open.
    let inSettings: Bool
    @EnvironmentObject private var sync: SaveSyncManager
    @EnvironmentObject private var library: GameLibrary
    @EnvironmentObject private var running: RunningGame

    func body(content: Content) -> some View {
        let conflict = sync.pendingConflicts.first
        let onTop = inSettings == sync.settingsOpen
        content.alert(
            conflict.map { "Which \(sync.itemDescription(for: $0)) for \(sync.title(for: $0, in: library))?" } ?? "",
            isPresented: Binding(get: { conflict != nil && onTop && !sync.isResolving }, set: { _ in }),
            presenting: conflict
        ) { conflict in
            Button("Keep iPhone") {
                sync.beginResolving(conflict)
                Task { await sync.resolve(conflict, keeping: .keepLocal, library: library, running: running) }
            }
            Button("Keep Cloud") {
                sync.beginResolving(conflict)
                Task { await sync.resolve(conflict, keeping: .keepRemote, library: library, running: running) }
            }
            Button("Decide Later", role: .cancel) {
                sync.decideLater(conflict, library: library)
            }
        } message: { conflict in
            Text(SyncConflictPrompt.details(for: conflict, item: sync.itemDescription(for: conflict),
                                            service: sync.service.title))
        }
        .onAppear { if inSettings { sync.settingsOpen = true } }
        .onDisappear { if inSettings { sync.settingsOpen = false } }
    }

    static func details(for conflict: SyncConflict, item: String, service: String) -> String {
        """
        This \(item) changed on this iPhone and in \(service) since they last matched.

        iPhone: \(describe(conflict.localModified, conflict.localSize))
        Cloud: \(describe(conflict.remoteModified, conflict.remoteSize))

        The one you don't keep is copied to Saves › Sync Backups.
        """
    }

    static func describe(_ date: Date, _ size: Int64?) -> String {
        let when = date.formatted(date: .abbreviated, time: .shortened)
        guard let size else { return when }
        return when + " · " + ByteCountFormatter.string(fromByteCount: size, countStyle: .file)
    }
}

extension View {
    func syncConflictPrompt(inSettings: Bool = false) -> some View { modifier(SyncConflictPrompt(inSettings: inSettings)) }
}
