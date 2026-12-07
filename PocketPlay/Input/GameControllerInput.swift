// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import Combine
import GameController

/// Maps MFi, Xbox, PlayStation and other extended gamepads, plus hardware
/// keyboards, onto the emulated buttons.
@MainActor
final class GameControllerInput: ObservableObject {
    @Published private(set) var connectedControllerName: String?

    /// Called when the Menu/Options button is pressed, so the game screen can open its menu.
    var onMenuPressed: (() -> Void)?

    private nonisolated(unsafe) var input: InputState
    private var observers: [NSObjectProtocol] = []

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
        GCController.controllers().forEach(attach)
        attachKeyboard()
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

    private func refreshConnected() {
        connectedControllerName = GCController.controllers().first?.vendorName
        if GCController.controllers().isEmpty {
            input.setAll([], source: .controller)
        }
    }

    private func attach(_ controller: GCController) {
        refreshConnected()
        guard let pad = controller.extendedGamepad else { return }
        pad.valueChangedHandler = { [weak self] pad, _ in
            self?.update(from: pad)
        }
        pad.buttonMenu.pressedChangedHandler = { [weak self] _, _, pressed in
            if pressed { Task { @MainActor in self?.onMenuPressed?() } }
        }
    }

    private nonisolated func update(from pad: GCExtendedGamepad) {
        var pressed = Set<GameButton>()
        // Face buttons: A/B follow position (right = A), the way handhelds lay them out.
        if pad.buttonB.isPressed { pressed.insert(.a) }
        if pad.buttonA.isPressed { pressed.insert(.b) }
        if pad.buttonX.isPressed { pressed.insert(.select) }
        if pad.buttonY.isPressed { pressed.insert(.start) }
        if pad.buttonOptions?.isPressed == true { pressed.insert(.select) }
        if pad.leftShoulder.isPressed || pad.leftTrigger.isPressed { pressed.insert(.l) }
        if pad.rightShoulder.isPressed || pad.rightTrigger.isPressed { pressed.insert(.r) }

        let dpad = pad.dpad
        let stick = pad.leftThumbstick
        let threshold: Float = 0.5
        if dpad.up.isPressed || stick.yAxis.value > threshold { pressed.insert(.up) }
        if dpad.down.isPressed || stick.yAxis.value < -threshold { pressed.insert(.down) }
        if dpad.left.isPressed || stick.xAxis.value < -threshold { pressed.insert(.left) }
        if dpad.right.isPressed || stick.xAxis.value > threshold { pressed.insert(.right) }

        input.setAll(pressed, source: .controller)
    }

    private func attachKeyboard() {
        guard let keyboard = GCKeyboard.coalesced?.keyboardInput else { return }
        keyboard.keyChangedHandler = { [weak self] keyboard, _, _, _ in
            self?.update(from: keyboard)
        }
    }

    private nonisolated func update(from keyboard: GCKeyboardInput) {
        let map: [(GCKeyCode, GameButton)] = [
            (.keyX, .a), (.keyZ, .b), (.returnOrEnter, .start), (.rightShift, .select),
            (.upArrow, .up), (.downArrow, .down), (.leftArrow, .left), (.rightArrow, .right),
            (.keyA, .l), (.keyS, .r),
        ]
        var pressed = Set<GameButton>()
        for (code, button) in map where keyboard.button(forKeyCode: code)?.isPressed == true {
            pressed.insert(button)
        }
        input.setAll(pressed, source: .keyboard)
    }
}
