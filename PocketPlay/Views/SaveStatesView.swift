// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A game's save states: as many as you like, newest first, each with a name,
/// a picture and a date, and a lock that keeps it from being deleted. Then the
/// automatic states (Settings › Automatic Save States), kept on this device.
struct SaveStatesView: View {
    let store: SaveStateStore
    let session: EmulatorSession
    let onMessage: (String) -> Void
    /// Called after a state loads, so the menu can close and the game carry on.
    var onLoaded: () -> Void = {}

    @Environment(\.dismiss) private var dismiss
    @State private var slots: [SaveStateSlot] = []
    @State private var automatic: [SaveStateSlot] = []
    @State private var versionWarning: SaveStateSlot?
    @State private var otherCoreMessage: String?
    @State private var renaming: SaveStateSlot?
    @State private var newName = ""
    @State private var overwriting: SaveStateSlot?
    @State private var editMode: EditMode = .inactive
    @State private var selection = Set<String>()

    private var resume: SaveStateSlot? { slots.first { $0.index == SaveStateStore.autoSlot } }
    private var states: [SaveStateSlot] { slots.filter { $0.index != SaveStateStore.autoSlot } }

    var body: some View {
        NavigationStack {
            List(selection: $selection) {
                if editMode == .inactive {
                    Section {
                        Button { saveNew() } label: {
                            Label("New Save State", systemImage: "plus.circle.fill")
                        }
                    }
                }
                if let resume, editMode == .inactive {
                    Section {
                        row(resume)
                    } footer: {
                        Text("Written when you leave the game.")
                    }
                }
                Section {
                    if states.isEmpty {
                        Text("No save states yet.").foregroundStyle(.secondary)
                    }
                    ForEach(states) { slot in
                        row(slot)
                            .tag(slot.id)
                            .swipeActions {
                                if !slot.locked {
                                    Button("Delete", role: .destructive) { delete([slot]) }
                                }
                                Button(slot.locked ? "Unlock" : "Lock") { toggleLock(slot) }.tint(.orange)
                                Button("Rename") { beginRename(slot) }.tint(.blue)
                            }
                            .contextMenu { menu(for: slot) }
                    }
                } header: {
                    Text("Save States")
                }
                if !automatic.isEmpty, editMode == .inactive {
                    Section {
                        ForEach(automatic) { slot in
                            row(slot)
                                .swipeActions {
                                    Button("Delete", role: .destructive) {
                                        store.deleteAutomatic(slot.index)
                                        refresh()
                                    }
                                    Button("Keep") { keep(slot) }.tint(.green)
                                }
                                .contextMenu {
                                    Button { keep(slot) } label: { Label("Keep as a Save State", systemImage: "pin") }
                                }
                        }
                    } header: {
                        Text("Automatic")
                    } footer: {
                        Text("The last \(SaveStateStore.automaticKept), on this device only. Keep one to make it a save state that syncs.")
                    }
                }
            }
            .environment(\.editMode, $editMode)
            .navigationTitle("Save States")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(editMode == .active ? "Cancel" : "Select") {
                        selection = []
                        editMode = editMode == .active ? .inactive : .active
                    }
                    .disabled(states.isEmpty)
                }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { dismiss() } }
                ToolbarItem(placement: .bottomBar) {
                    if editMode == .active {
                        Button("Delete \(selection.count)", role: .destructive) {
                            delete(states.filter { selection.contains($0.id) })
                            selection = []
                            editMode = .inactive
                        }
                        .disabled(selection.isEmpty)
                    }
                }
            }
            .onAppear(perform: refresh)
            .alert("Load a state from another version?", isPresented: Binding(get: { versionWarning != nil },
                                                                             set: { if !$0 { versionWarning = nil } })) {
                Button("Load Anyway") { if let slot = versionWarning { load(slot, confirmed: true) } }
                Button("Cancel", role: .cancel) {}
            } message: {
                let running = session.emulationCore.stamp
                Text(versionWarning.flatMap { $0.isAutomatic ? nil : $0.index }.flatMap {
                    SaveStateStore.warning(for: store.compatibility(of: $0, with: running), running: running)
                } ?? "")
            }
            .alert("Made with another core", isPresented: Binding(get: { otherCoreMessage != nil },
                                                                 set: { if !$0 { otherCoreMessage = nil } })) {
                Button("OK", role: .cancel) {}
            } message: {
                Text(otherCoreMessage ?? "")
            }
            .alert("Rename Save State", isPresented: Binding(get: { renaming != nil }, set: { if !$0 { renaming = nil } })) {
                TextField("Name", text: $newName)
                Button("Save") {
                    if let slot = renaming { store.rename(slot.index, to: newName) }
                    renaming = nil
                    refresh()
                }
                Button("Cancel", role: .cancel) { renaming = nil }
            }
            .confirmationDialog(overwriting.map { "Save over \u{201C}\($0.name)\u{201D}?" } ?? "",
                                isPresented: Binding(get: { overwriting != nil }, set: { if !$0 { overwriting = nil } }),
                                titleVisibility: .visible) {
                Button("Save Over It", role: .destructive) {
                    if let slot = overwriting { save(over: slot) }
                    overwriting = nil
                }
                Button("Cancel", role: .cancel) { overwriting = nil }
            }
        }
    }

    @ViewBuilder
    private func menu(for slot: SaveStateSlot) -> some View {
        Button { load(slot) } label: { Label("Load", systemImage: "play.fill") }
        Button { beginRename(slot) } label: { Label("Rename", systemImage: "pencil") }
        Button { toggleLock(slot) } label: {
            Label(slot.locked ? "Unlock" : "Lock", systemImage: slot.locked ? "lock.open" : "lock")
        }
        if !slot.locked {
            Button { overwriting = slot } label: { Label("Save Over It", systemImage: "square.and.arrow.down") }
            Button(role: .destructive) { delete([slot]) } label: { Label("Delete", systemImage: "trash") }
        }
    }

    private func row(_ slot: SaveStateSlot) -> some View {
        HStack(spacing: 12) {
            thumbnail(for: slot)
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Text(slot.name).font(.headline).lineLimit(1)
                    if slot.locked {
                        Image(systemName: "lock.fill").font(.caption).foregroundStyle(.secondary)
                            .accessibilityLabel("Locked")
                    }
                }
                if let date = slot.date {
                    Text(date, format: .dateTime.month().day().hour().minute())
                        .font(.caption).foregroundStyle(.secondary)
                }
                if !slot.isAutomatic, let made = store.stamp(in: slot.index), made.name != session.emulationCore.name {
                    Text("Made with \(made.name)").font(.caption).foregroundStyle(.orange)
                }
            }
            Spacer()
            if editMode == .inactive {
                Button("Load") { load(slot) }
                    .buttonStyle(.borderedProminent)
                    .accessibilityLabel("Load \(slot.name)")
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

    private func refresh() {
        slots = store.slots()
        automatic = store.automaticSlots()
    }

    static func defaultName(_ date: Date = Date()) -> String {
        date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func saveNew() {
        let slot = store.newSlotID()
        store.save(slot: slot, session: session, name: Self.defaultName()) { ok in
            refresh()
            onMessage(ok ? "Saved" : "Couldn't save")
        }
    }

    private func save(over slot: SaveStateSlot) {
        store.save(slot: slot.index, session: session) { ok in
            refresh()
            onMessage(ok ? "Saved over \(slot.name)" : "Couldn't save")
        }
    }

    private func beginRename(_ slot: SaveStateSlot) {
        newName = slot.name
        renaming = slot
    }

    private func toggleLock(_ slot: SaveStateSlot) {
        store.setLocked(slot.index, !slot.locked)
        refresh()
    }

    /// Locked states are never deleted.
    private func delete(_ chosen: [SaveStateSlot]) {
        for slot in chosen where !slot.locked { store.delete(slot.index) }
        refresh()
    }

    private func keep(_ slot: SaveStateSlot) {
        store.keepAutomatic(slot.index)
        refresh()
        onMessage("Kept as a save state")
    }

    private func load(_ slot: SaveStateSlot, confirmed: Bool = false) {
        let running = session.emulationCore.stamp
        if !slot.isAutomatic {
            switch store.compatibility(of: slot.index, with: running) {
            case .compatible: break
            case .otherCore(let saved):
                otherCoreMessage = SaveStateStore.warning(for: .otherCore(saved), running: running)
                return
            case .otherVersion:
                if !confirmed {
                    versionWarning = slot
                    return
                }
            }
        }
        let done: (Bool) -> Void = { ok in
            if ok {
                dismiss()
                onLoaded()
            }
            onMessage(ok ? "Loaded \(slot.name)" : "Couldn't load that state")
        }
        if slot.isAutomatic {
            store.loadAutomatic(slot.index, session: session, completion: done)
        } else {
            store.load(slot: slot.index, session: session, completion: done)
        }
    }
}
