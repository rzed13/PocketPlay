// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import GameController
import SwiftUI

/// Settings › Controllers: the controllers and keyboard the app knows, each
/// with its own button mapping.
struct ControllersView: View {
    @State private var connected: [GCController] = GCController.controllers()
    @State private var hasKeyboard = GCKeyboard.coalesced != nil
    @AppStorage(HideTouchControlsSetting.key) private var hideTouchControls = true

    var body: some View {
        Form {
            Section {
                Toggle("Hide Touch Controls When a Controller Is Connected", isOn: $hideTouchControls)
            } footer: {
                Text("The game fills the screen while a controller is connected. Open the menu with the controller's Menu button, or tap the screen for a small menu key in the corner.")
            }
            Section {
                ForEach(gamepadKinds, id: \.self) { kind in
                    NavigationLink {
                        ControllerMappingView(kind: kind)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(kind.title)
                            Text(subtitle(for: kind)).font(.footnote).foregroundStyle(.secondary)
                        }
                    }
                }
                NavigationLink {
                    ControllerMappingView(kind: .keyboard)
                } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Keyboard")
                        Text(hasKeyboard ? "Connected" : "Not connected").font(.footnote).foregroundStyle(.secondary)
                    }
                }
            } footer: {
                Text(gamepadKinds.isEmpty
                     ? "Connect a controller over Bluetooth to change its buttons. Each kind of controller keeps its own buttons."
                     : "Each kind of controller keeps its own buttons.")
            }
        }
        .navigationTitle("Controllers")
        .navigationBarTitleDisplayMode(.inline)
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidConnect)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .GCControllerDidDisconnect)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidConnect)) { _ in refresh() }
        .onReceive(NotificationCenter.default.publisher(for: .GCKeyboardDidDisconnect)) { _ in refresh() }
    }

    private func refresh() {
        connected = GCController.controllers()
        hasKeyboard = GCKeyboard.coalesced != nil
    }

    /// Connected gamepads, then any whose buttons were changed before.
    private var gamepadKinds: [ControllerKind] {
        var kinds: [ControllerKind] = []
        for controller in connected where controller.extendedGamepad != nil {
            let kind = ControllerInputs.kind(of: controller)
            if !kinds.contains(kind) { kinds.append(kind) }
        }
        for kind in ControllerMapping.savedGamepadKinds() where !kinds.contains(kind) {
            kinds.append(kind)
        }
        return kinds
    }

    private func subtitle(for kind: ControllerKind) -> String {
        let names = connected.filter { ControllerInputs.kind(of: $0) == kind }.compactMap(\.vendorName)
        return names.isEmpty ? "Not connected" : names.joined(separator: ", ")
    }
}

/// One controller kind's buttons. Tap an action, then press the button to use for it.
struct ControllerMappingView: View {
    let kind: ControllerKind

    @State private var mapping: ControllerMapping
    @State private var listening: ControllerAction?
    /// Listening to add another input (rather than replace them).
    @State private var adding = false
    @State private var confirmReset = false
    @StateObject private var listener = ButtonListener()

    init(kind: ControllerKind) {
        self.kind = kind
        _mapping = State(initialValue: ControllerMapping.load(kind))
    }

    var body: some View {
        Form {
            Section {
                ForEach(ControllerAction.allCases.filter { $0.gameButton != nil }) { row($0) }
            } header: {
                Text("Game Buttons")
            } footer: {
                Text(listening == nil
                     ? "Tap a button, then press the \(kind == .keyboard ? "key" : "button") to use for it. Tap + to add another, so either works (say the d-pad and the left stick). Swipe or touch and hold to remove one. An input can only do one thing, so it moves off any other button."
                     : "Press the \(kind == .keyboard ? "key" : "button") to \(adding ? "add" : "use"), or tap Cancel.")
            }
            Section("Shortcuts") {
                ForEach(ControllerAction.allCases.filter { $0.gameButton == nil }) { row($0) }
            }
            Section {
                Button("Reset to Defaults", role: .destructive) { confirmReset = true }
                    .disabled(mapping == ControllerMapping.defaults(for: kind))
            }
        }
        .navigationTitle(kind.title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if listening != nil {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { stopListening() } }
            }
        }
        .confirmationDialog("Reset \(kind.title) buttons to the defaults?", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("Reset to Defaults", role: .destructive) {
                ControllerMapping.reset(kind)
                mapping = ControllerMapping.load(kind)
            }
        }
        .onDisappear { stopListening() }
    }

    private func row(_ action: ControllerAction) -> some View {
        HStack(spacing: 14) {
            Button {
                listening == action ? stopListening() : startListening(for: action, adding: false)
            } label: {
                LabeledContent(action.title) {
                    if listening == action {
                        Text(kind == .keyboard ? "Press a key…" : "Press a button…").foregroundStyle(.tint)
                    } else {
                        Text(inputNames(for: action)).foregroundStyle(.secondary).multilineTextAlignment(.trailing)
                    }
                }
                .contentShape(Rectangle())
            }
            .foregroundStyle(.primary)
            Button {
                listening == action ? stopListening() : startListening(for: action, adding: true)
            } label: {
                Image(systemName: "plus.circle")
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("Add another input for \(action.title)")
        }
        .swipeActions {
            ForEach(mapping.inputs(for: action), id: \.self) { input in
                Button("Remove \(name(of: input))", role: .destructive) { remove(input, from: action) }
            }
        }
        .contextMenu {
            ForEach(mapping.inputs(for: action), id: \.self) { input in
                Button("Remove \(name(of: input))", role: .destructive) { remove(input, from: action) }
            }
            if !mapping.inputs(for: action).isEmpty {
                Button("Clear All", role: .destructive) {
                    mapping.clear(action)
                    mapping.save(kind)
                }
            }
        }
        .accessibilityHint(listening == action ? "Waiting for a button press" : "Double-tap, then press a button to use")
    }

    private func inputNames(for action: ControllerAction) -> String {
        let ids = mapping.inputs(for: action)
        guard !ids.isEmpty else { return "Not set" }
        return ids.map(name(of:)).joined(separator: ", ")
    }

    private func name(of input: String) -> String {
        let pad = GCController.controllers().first { ControllerInputs.kind(of: $0) == kind }?.extendedGamepad
        return ControllerInputs.name(of: input, pad: pad, keyboard: GCKeyboard.coalesced?.keyboardInput)
    }

    private func remove(_ input: String, from action: ControllerAction) {
        mapping.remove(input, from: action)
        mapping.save(kind)
    }

    private func startListening(for action: ControllerAction, adding: Bool) {
        stopListening()
        listening = action
        self.adding = adding
        listener.start(kind: kind) { input in
            guard listening == action else { return }
            if self.adding { mapping.add(input, to: action) } else { mapping.assign(input, to: action) }
            stopListening()
            mapping.save(kind)
        }
    }

    private func stopListening() {
        guard listening != nil else { return }
        listening = nil
        listener.stop()
    }
}

/// Waits for the next button or key pressed on one kind of controller. While
/// it listens it holds the controllers' handlers; stopping hands them back.
@MainActor
final class ButtonListener: ObservableObject {
    private var controllers: [GCController] = []
    private var keyboard: GCKeyboardInput?

    func start(kind: ControllerKind, onInput: @escaping @MainActor (String) -> Void) {
        stop(handBack: false)
        if kind == .keyboard {
            keyboard = GCKeyboard.coalesced?.keyboardInput
            keyboard?.keyChangedHandler = { _, _, code, pressed in
                guard pressed else { return }
                Task { @MainActor in onInput("key.\(code.rawValue)") }
            }
            return
        }
        controllers = GCController.controllers().filter { ControllerInputs.kind(of: $0) == kind }
        for controller in controllers {
            guard let pad = controller.extendedGamepad else { continue }
            // Inputs already held when listening starts don't count.
            var held = ControllerInputs.pressed(on: pad)
            pad.buttonMenu.pressedChangedHandler = nil
            pad.valueChangedHandler = { pad, _ in
                let now = ControllerInputs.pressed(on: pad)
                let new = now.subtracting(held)
                held = now
                // A button over a stick direction, if a press moved both.
                guard let input = new.min(by: { ($0.contains("Stick.") ? 1 : 0, $0) < ($1.contains("Stick.") ? 1 : 0, $1) })
                else { return }
                Task { @MainActor in onInput(input) }
            }
        }
    }

    /// Lets go of the controllers and tells the game to take them back.
    func stop(handBack: Bool = true) {
        for controller in controllers { controller.extendedGamepad?.valueChangedHandler = nil }
        keyboard?.keyChangedHandler = nil
        let hadAny = !controllers.isEmpty || keyboard != nil
        controllers = []
        keyboard = nil
        if handBack && hadAny {
            NotificationCenter.default.post(name: .controllerMappingChanged, object: nil)
        }
    }
}
