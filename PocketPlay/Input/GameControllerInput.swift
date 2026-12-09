// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation
import GameController

/// Maps MFi, Xbox, PlayStation and other extended gamepads, plus hardware
/// keyboards, onto the emulated buttons, using each controller kind's mapping
/// from Settings › Controllers.
@MainActor
final class GameControllerInput: ObservableObject {
    @Published private(set) var connectedControllerName: String?
    /// A gamepad (not just a keyboard) is connected: the touch controls can step aside.
    @Published private(set) var hasGamepad = false

    /// Called when the mapped Menu input is pressed, so the game screen can open its menu.
    var onMenuPressed: (() -> Void)?
    /// Called when the mapped Fast Forward input is pressed.
    var onFastForwardPressed: (() -> Void)?

    private nonisolated(unsafe) var input: InputState
    /// The game has X and Y buttons (SNES, DS, 3DS).
    nonisolated(unsafe) var fourFaceButtons = false
    /// The game has a circle pad (3DS): the left stick drives it instead of the d-pad.
    nonisolated(unsafe) var analogStick = false
    private var observers: [NSObjectProtocol] = []

    /// Mappings and last-held actions, read on the controller callback queue.
    private nonisolated let lock = NSLock()
    private nonisolated(unsafe) var mappings: [ControllerKind: ControllerMapping] = [:]
    private nonisolated(unsafe) var held: [String: Set<ControllerAction>] = [:]

    init(input: InputState) {
        self.input = input
        let center = NotificationCenter.default
        observers.append(center.addObserver(forName: .GCControllerDidConnect, object: nil, queue: .main) { [weak self] note in
            guard let controller = note.object as? GCController else { return }
            Task { @MainActor in self?.attach(controller) }
        })
        observers.append(center.addObserver(forName: .GCControllerDidDisconnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.refreshConnected() }
        })
        observers.append(center.addObserver(forName: .GCKeyboardDidConnect, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.attachKeyboard() }
        })
        // A mapping was changed, or Settings finished listening for a button: take the controllers back.
        observers.append(center.addObserver(forName: .controllerMappingChanged, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.attachAll() }
        })
        attachAll()
        GCController.startWirelessControllerDiscovery()
    }

    deinit {
        observers.forEach { NotificationCenter.default.removeObserver($0) }
        GCController.stopWirelessControllerDiscovery()
    }

    /// Points controller input at a new game session.
    func retarget(to input: InputState) {
        self.input.clear()
        self.input = input
    }

    private func attachAll() {
        lock.lock(); mappings = [:]; held = [:]; lock.unlock()
        refreshConnected()
        GCController.controllers().forEach(attach)
        attachKeyboard()
    }

    private func refreshConnected() {
        connectedControllerName = GCController.controllers().first?.vendorName
        hasGamepad = GCController.controllers().contains { $0.extendedGamepad != nil }
        if GCController.controllers().isEmpty {
            input.setAll([], source: .controller)
        }
    }

    private func attach(_ controller: GCController) {
        refreshConnected()
        guard let pad = controller.extendedGamepad else { return }
        let kind = ControllerInputs.kind(of: controller)
        let id = "pad.\(ObjectIdentifier(controller).hashValue)"
        // The Menu button reports through its own handler on some controllers.
        pad.buttonMenu.pressedChangedHandler = nil
        pad.valueChangedHandler = { [weak self] pad, _ in
            guard let self else { return }
            var pressed = ControllerInputs.pressed(on: pad)
            if self.analogStick {
                let stick = pad.leftThumbstick
                var value = SIMD2(stick.xAxis.value, stick.yAxis.value)
                // A small dead zone, so a resting stick doesn't drift.
                if (value * value).sum().squareRoot() < 0.12 { value = .zero }
                self.input.setAnalog(value, source: .controller)
                pressed.subtract(["leftStick.up", "leftStick.down", "leftStick.left", "leftStick.right"])
            }
            self.update(pressed, kind: kind, id: id, source: .controller)
        }
    }

    private func attachKeyboard() {
        guard let keyboard = GCKeyboard.coalesced?.keyboardInput else { return }
        keyboard.keyChangedHandler = { [weak self] keyboard, _, _, _ in
            self?.update(ControllerInputs.pressed(on: keyboard), kind: .keyboard, id: "keyboard", source: .keyboard)
        }
    }

    private nonisolated func update(_ pressed: Set<String>, kind: ControllerKind, id: String, source: InputState.Source) {
        lock.lock()
        let mapping = mappings[kind] ?? ControllerMapping.load(kind)
        mappings[kind] = mapping
        let result = mapping.resolve(pressed, previous: held[id] ?? [], fourFaceButtons: fourFaceButtons)
        held[id] = result.held
        lock.unlock()

        input.setAll(result.buttons, source: source)
        input.setRewinding(result.held.contains(.rewind), source: source)
        if !result.justPressed.isEmpty {
            Task { @MainActor [weak self] in
                if result.justPressed.contains(.menu) { self?.onMenuPressed?() }
                if result.justPressed.contains(.fastForward) { self?.onFastForwardPressed?() }
            }
        }
    }
}
