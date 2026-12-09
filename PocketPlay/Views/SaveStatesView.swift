// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

struct SaveStatesView: View {
    let store: SaveStateStore
    let session: EmulatorSession
    let onMessage: (String) -> Void
    /// Called after a state loads, so the menu can close and the game carry on.
    var onLoaded: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var slots: [SaveStateSlot] = []
    @State private var versionWarningSlot: Int?
    @State private var otherCoreMessage: String?

    var body: some View {
        NavigationStack {
            List {
                ForEach(slots) { slot in
                    HStack(spacing: 12) {
                        thumbnail(for: slot)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(slot.index == SaveStateStore.autoSlot ? "Auto (on exit)" : "Slot \(slot.index)")
                                .font(.headline)
                            if let date = slot.date {
                                Text(date, format: .dateTime.month().day().hour().minute())
                                    .font(.caption).foregroundStyle(.secondary)
                            } else {
                                Text("Empty").font(.caption).foregroundStyle(.secondary)
                            }
                            if !slot.isEmpty, let made = store.stamp(in: slot.index),
                               made.name != session.emulationCore.name {
                                Text("Made with \(made.name)").font(.caption).foregroundStyle(.orange)
                            }
                        }
                        Spacer()
                        if slot.index != SaveStateStore.autoSlot {
                            Button("Save") { save(slot.index) }.buttonStyle(.bordered)
                        }
                        Button("Load") { load(slot.index) }
                            .buttonStyle(.borderedProminent)
                            .disabled(slot.isEmpty)
                    }
                    .swipeActions {
                        if !slot.isEmpty {
                            Button("Delete", role: .destructive) {
                                store.delete(slot.index)
                                refresh()
                            }
                        }
                    }
                }
            }
            .navigationTitle("Save States")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
            }
            .onAppear(perform: refresh)
            .alert("Load a state from another version?", isPresented: Binding(get: { versionWarningSlot != nil },
                                                                             set: { if !$0 { versionWarningSlot = nil } })) {
                Button("Load Anyway") { if let slot = versionWarningSlot { load(slot, confirmed: true) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                let running = session.emulationCore.stamp
                Text(versionWarningSlot.flatMap {
                    SaveStateStore.warning(for: store.compatibility(of: $0, with: running), running: running)
                } ?? "")
            }
            .alert("Made with another core", isPresented: Binding(get: { otherCoreMessage != nil },
                                                                 set: { if !$0 { otherCoreMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(otherCoreMessage ?? "")
            }
        }
    }

    private func thumbnail(for slot: SaveStateSlot) -> some View {
        Group {
            if let image = slot.thumbnail {
                Image(uiImage: image).interpolation(.none).resizable()
            } else {
                Color.secondary.opacity(0.2)
            }
        }
        .aspectRatio(DisplaySettings.aspect(for: session.game.platform), contentMode: .fit)
        .frame(width: 72)
        .clipShape(RoundedRectangle(cornerRadius: 6))
    }

    private func refresh() { slots = store.slots() }

    private func save(_ index: Int) {
        store.save(slot: index, session: session) { ok in
            refresh()
            onMessage(ok ? "Saved to slot \(index)" : "Couldn't save")
        }
    }

    private func load(_ index: Int, confirmed: Bool = false) {
        let running = session.emulationCore.stamp
        switch store.compatibility(of: index, with: running) {
        case .compatible: break
        case .otherCore(let saved):
            otherCoreMessage = SaveStateStore.warning(for: .otherCore(saved), running: running)
            return
        case .otherVersion:
            if !confirmed {
                versionWarningSlot = index
                return
            }
        }
        store.load(slot: index, session: session) { ok in
            if ok {
                dismiss()
                onLoaded()
            }
            onMessage(ok ? (index == SaveStateStore.autoSlot ? "Loaded resume point" : "Loaded slot \(index)")
                         : "Couldn't load that state")
        }
    }
}
