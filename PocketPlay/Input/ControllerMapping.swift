// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import GameController

/// Something a controller button can do in a game.
enum ControllerAction: String, CaseIterable, Identifiable, Codable {
    case a, b, x, y, l, r, start, select, up, down, left, right, menu, fastForward, rewind

    var id: String { rawValue }

    var title: String {
        switch self {
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .l: return "L"
        case .r: return "R"
        case .start: return "Start"
        case .select: return "Select"
        case .up: return "Up"
        case .down: return "Down"
        case .left: return "Left"
        case .right: return "Right"
        case .menu: return "Menu"
        case .fastForward: return "Fast Forward"
        case .rewind: return "Rewind (Hold)"
        }
    }

    /// The emulated button, for actions that are one.
    var gameButton: GameButton? {
        switch self {
        case .a: return .a
        case .b: return .b
        case .x: return .x
        case .y: return .y
        case .l: return .l
        case .r: return .r
        case .start: return .start
        case .select: return .select
        case .up: return .up
        case .down: return .down
        case .left: return .left
        case .right: return .right
        case .menu, .fastForward, .rewind: return nil
        }
    }
}

/// Which kind of controller a mapping belongs to. Each kind keeps its own.
enum ControllerKind: Hashable {
    case gamepad(String)   // the controller's product category, e.g. "DualSense"
    case keyboard

    var storageKey: String {
        switch self {
        case .gamepad(let category): return "controls.gamepad." + category
        case .keyboard: return "controls.keyboard"
        }
    }

    var title: String {
        switch self {
        case .gamepad(let category): return category
        case .keyboard: return "Keyboard"
        }
    }
}

/// Action → physical inputs for one kind of controller. Inputs are stable ids:
/// gamepad element names ("buttonA", "dpad.up", ...) or "key.<HID usage>".
struct ControllerMapping: Equatable {
    private(set) var inputs: [ControllerAction: [String]]

    // MARK: Defaults (the layout used before remapping existed)

    static let defaultGamepad = ControllerMapping(inputs: [
        // Face buttons follow position (right = A), the way handhelds lay them out.
        .a: ["buttonB"], .b: ["buttonA"],
        // X and Y (SNES, DS, 3DS) by position too: top and left.
        .x: ["buttonY"], .y: ["buttonX"],
        .select: ["buttonX", "buttonOptions"], .start: ["buttonY"],
        .l: ["leftShoulder", "leftTrigger"], .r: ["rightShoulder", "rightTrigger"],
        .up: ["dpad.up", "leftStick.up"], .down: ["dpad.down", "leftStick.down"],
        .left: ["dpad.left", "leftStick.left"], .right: ["dpad.right", "leftStick.right"],
        .menu: ["buttonMenu", "buttonHome"], .fastForward: [], .rewind: [],
    ])

    static let defaultKeyboard = ControllerMapping(inputs: [
        .a: [key(.keyX)], .b: [key(.keyZ)], .x: [key(.keyD)], .y: [key(.keyC)], .start: [key(.returnOrEnter)], .select: [key(.rightShift)],
        .up: [key(.upArrow)], .down: [key(.downArrow)], .left: [key(.leftArrow)], .right: [key(.rightArrow)],
        .l: [key(.keyA)], .r: [key(.keyS)], .menu: [key(.escape)], .fastForward: [key(.tab)],
        .rewind: [key(.deleteOrBackspace)],
    ])

    static func key(_ code: GCKeyCode) -> String { "key.\(code.rawValue)" }

    static func defaults(for kind: ControllerKind) -> ControllerMapping {
        kind == .keyboard ? defaultKeyboard : defaultGamepad
    }

    // MARK: Changing

    /// Makes `input` the only input for `action`, and takes it off any other action.
    mutating func assign(_ input: String, to action: ControllerAction) {
        for other in ControllerAction.allCases {
            inputs[other]?.removeAll { $0 == input }
        }
        inputs[action] = [input]
    }

    /// Adds `input` to the inputs for `action`, keeping the ones it has, and takes it off
    /// any other action.
    mutating func add(_ input: String, to action: ControllerAction) {
        for other in ControllerAction.allCases where other != action {
            inputs[other]?.removeAll { $0 == input }
        }
        var list = inputs[action] ?? []
        if !list.contains(input) { list.append(input) }
        inputs[action] = list
    }

    /// Takes one input off `action`, leaving its others.
    mutating func remove(_ input: String, from action: ControllerAction) {
        inputs[action]?.removeAll { $0 == input }
    }

    mutating func clear(_ action: ControllerAction) {
        inputs[action] = []
    }

    func inputs(for action: ControllerAction) -> [String] { inputs[action] ?? [] }

    /// The actions a set of pressed inputs triggers.
    func actions(for pressed: Set<String>) -> Set<ControllerAction> {
        Set(ControllerAction.allCases.filter { action in inputs(for: action).contains(where: pressed.contains) })
    }

    /// What a controller's held inputs mean right now: the emulated buttons to
    /// hold, and the one-shot actions (Menu, Fast Forward) that have just been
    /// pressed, given the actions that were held last time.
    ///
    /// Consoles with only A and B ignore X and Y, so those inputs keep their
    /// handheld jobs (by default the gamepad's X and Y are Select and Start).
    /// On consoles with X and Y (`fourFaceButtons`) an input set for X or Y
    /// does only that. If that leaves Start with no input of its own, the
    /// Menu input becomes Start and the game menu moves to Home or a press of
    /// the right stick.
    func resolve(_ pressed: Set<String>, previous: Set<ControllerAction>, fourFaceButtons: Bool = false)
        -> (buttons: Set<GameButton>, held: Set<ControllerAction>, justPressed: Set<ControllerAction>) {
        var held = actions(for: pressed)
        if !fourFaceButtons {
            held.subtract([.x, .y])
        } else {
            let faces = Set(inputs(for: .x) + inputs(for: .y))
            held = actions(for: pressed.subtracting(faces))
                .union(actions(for: pressed.intersection(faces)).intersection([.x, .y]))
            if Set(inputs(for: .start)).isSubset(of: faces) {
                let menuInputs = Set(inputs(for: .menu))
                if !pressed.isDisjoint(with: menuInputs) {
                    held.remove(.menu)
                    held.insert(.start)
                }
                if !pressed.isDisjoint(with: Self.menuWhenMenuIsStart) { held.insert(.menu) }
            }
        }
        let buttons = Set(held.compactMap(\.gameButton))
        let justPressed = held.subtracting(previous).filter { $0.gameButton == nil }
        return (buttons, held, justPressed)
    }

    /// Opens the game menu when the Menu input has become Start (see `resolve`).
    static let menuWhenMenuIsStart: Set<String> = ["buttonHome", "rightThumbstickButton"]

    // MARK: Storage

    /// Saved mappings carry this, so older ones are brought up to date once.
    static let storageVersion = 2
    private static let versionKey = "_version"

    static func load(_ kind: ControllerKind, defaults store: UserDefaults = .standard) -> ControllerMapping {
        guard let saved = store.dictionary(forKey: kind.storageKey) as? [String: [String]] else {
            return defaults(for: kind)
        }
        var inputs: [ControllerAction: [String]] = [:]
        for action in ControllerAction.allCases {
            inputs[action] = saved[action.rawValue] ?? defaults(for: kind).inputs(for: action)
        }
        var mapping = ControllerMapping(inputs: inputs)
        let version = saved[versionKey]?.first.flatMap(Int.init) ?? 1
        if version < storageVersion {
            if kind != .keyboard { mapping.migrateMovement() }
            mapping.save(kind, defaults: store, notify: false)
        }
        return mapping
    }

    /// Mappings from before an input could have several: a direction set to just the d-pad
    /// (or just the left stick) gets the other back too, unless that's now doing something else.
    mutating func migrateMovement() {
        for direction in ["up", "down", "left", "right"] {
            guard let action = ControllerAction(rawValue: direction) else { continue }
            let pad = "dpad.\(direction)", stick = "leftStick.\(direction)"
            let list = inputs(for: action)
            for (has, missing) in [(pad, stick), (stick, pad)] where list.contains(has) && !list.contains(missing) {
                let usedElsewhere = ControllerAction.allCases.contains { $0 != action && inputs(for: $0).contains(missing) }
                if !usedElsewhere { inputs[action] = list + [missing] }
            }
        }
    }

    func save(_ kind: ControllerKind, defaults store: UserDefaults = .standard, notify: Bool = true) {
        var saved: [String: [String]] = [:]
        for (action, list) in inputs { saved[action.rawValue] = list }
        saved[Self.versionKey] = [String(Self.storageVersion)]
        store.set(saved, forKey: kind.storageKey)
        if notify { NotificationCenter.default.post(name: .controllerMappingChanged, object: nil) }
    }

    /// Gamepad kinds whose buttons have been changed, so they can be edited while unplugged.
    static func savedGamepadKinds(defaults store: UserDefaults = .standard) -> [ControllerKind] {
        let prefix = ControllerKind.gamepad("").storageKey
        return store.dictionaryRepresentation().keys
            .filter { $0.hasPrefix(prefix) && $0.count > prefix.count }
            .sorted()
            .map { .gamepad(String($0.dropFirst(prefix.count))) }
    }

    static func reset(_ kind: ControllerKind, defaults store: UserDefaults = .standard) {
        store.removeObject(forKey: kind.storageKey)
        NotificationCenter.default.post(name: .controllerMappingChanged, object: nil)
    }
}

extension Notification.Name {
    /// Posted when a mapping is saved or reset, and when remapping ends,
    /// so game controllers take their handlers back.
    static let controllerMappingChanged = Notification.Name("PocketPlay.controllerMappingChanged")
}

// MARK: - Reading controllers

enum ControllerInputs {
    static func kind(of controller: GCController) -> ControllerKind {
        .gamepad(controller.productCategory.isEmpty ? "Controller" : controller.productCategory)
    }

    /// Every input on a gamepad that can be mapped, by id.
    static func buttons(of pad: GCExtendedGamepad) -> [(id: String, button: GCControllerButtonInput)] {
        var list: [(String, GCControllerButtonInput)] = [
            ("buttonA", pad.buttonA), ("buttonB", pad.buttonB), ("buttonX", pad.buttonX), ("buttonY", pad.buttonY),
            ("leftShoulder", pad.leftShoulder), ("rightShoulder", pad.rightShoulder),
            ("leftTrigger", pad.leftTrigger), ("rightTrigger", pad.rightTrigger),
            ("buttonMenu", pad.buttonMenu),
            ("dpad.up", pad.dpad.up), ("dpad.down", pad.dpad.down),
            ("dpad.left", pad.dpad.left), ("dpad.right", pad.dpad.right),
            ("leftStick.up", pad.leftThumbstick.up), ("leftStick.down", pad.leftThumbstick.down),
            ("leftStick.left", pad.leftThumbstick.left), ("leftStick.right", pad.leftThumbstick.right),
            ("rightStick.up", pad.rightThumbstick.up), ("rightStick.down", pad.rightThumbstick.down),
            ("rightStick.left", pad.rightThumbstick.left), ("rightStick.right", pad.rightThumbstick.right),
        ]
        if let options = pad.buttonOptions { list.append(("buttonOptions", options)) }
        if let home = pad.buttonHome { list.append(("buttonHome", home)) }
        if let l3 = pad.leftThumbstickButton { list.append(("leftThumbstickButton", l3)) }
        if let r3 = pad.rightThumbstickButton { list.append(("rightThumbstickButton", r3)) }
        return list
    }

    /// How far a stick must lean before it counts as a direction (past the dead zone).
    static let stickThreshold: Float = 0.4

    /// Ids of the gamepad inputs held down now. Sticks count once past the dead zone.
    static func pressed(on pad: GCExtendedGamepad) -> Set<String> {
        var set = Set<String>()
        for (id, button) in buttons(of: pad) {
            let isStick = id.hasPrefix("leftStick.") || id.hasPrefix("rightStick.")
            if isStick ? button.value > stickThreshold : button.isPressed { set.insert(id) }
        }
        return set
    }

    /// Ids of the keys held down now.
    static func pressed(on keyboard: GCKeyboardInput) -> Set<String> {
        var set = Set<String>()
        for code in keyCodes where keyboard.button(forKeyCode: code)?.isPressed == true {
            set.insert("key.\(code.rawValue)")
        }
        return set
    }

    /// Letters, digits, arrows, modifiers and the other standard keys (HID usages 4-231).
    private static let keyCodes: [GCKeyCode] = (4...231).map { GCKeyCode(rawValue: $0) }

    /// A readable name for an input id.
    static func name(of id: String, pad: GCExtendedGamepad? = nil, keyboard: GCKeyboardInput? = nil) -> String {
        if id.hasPrefix("key."), let raw = Int(id.dropFirst(4)) {
            if let name = keyboard?.button(forKeyCode: GCKeyCode(rawValue: raw))?.localizedName, !name.isEmpty {
                return name
            }
            return keyNames[raw] ?? "Key \(raw)"
        }
        if let pad, let button = buttons(of: pad).first(where: { $0.id == id })?.button,
           let name = button.localizedName, !name.isEmpty {
            return name
        }
        return genericNames[id] ?? id
    }

    private static let genericNames: [String: String] = [
        "buttonA": "A (bottom)", "buttonB": "B (right)", "buttonX": "X (left)", "buttonY": "Y (top)",
        "leftShoulder": "Left Shoulder", "rightShoulder": "Right Shoulder",
        "leftTrigger": "Left Trigger", "rightTrigger": "Right Trigger",
        "buttonMenu": "Menu", "buttonOptions": "Options", "buttonHome": "Home",
        "leftThumbstickButton": "Left Stick Press", "rightThumbstickButton": "Right Stick Press",
        "dpad.up": "D-pad Up", "dpad.down": "D-pad Down", "dpad.left": "D-pad Left", "dpad.right": "D-pad Right",
        "leftStick.up": "Left Stick Up", "leftStick.down": "Left Stick Down",
        "leftStick.left": "Left Stick Left", "leftStick.right": "Left Stick Right",
        "rightStick.up": "Right Stick Up", "rightStick.down": "Right Stick Down",
        "rightStick.left": "Right Stick Left", "rightStick.right": "Right Stick Right",
    ]

    private static let keyNames: [Int: String] = {
        var names: [Int: String] = [:]
        for (i, letter) in "ABCDEFGHIJKLMNOPQRSTUVWXYZ".enumerated() { names[4 + i] = String(letter) }
        for (i, digit) in "1234567890".enumerated() { names[30 + i] = String(digit) }
        names[GCKeyCode.returnOrEnter.rawValue] = "Return"
        names[GCKeyCode.escape.rawValue] = "Escape"
        names[GCKeyCode.deleteOrBackspace.rawValue] = "Delete"
        names[GCKeyCode.tab.rawValue] = "Tab"
        names[GCKeyCode.spacebar.rawValue] = "Space"
        names[GCKeyCode.upArrow.rawValue] = "Up Arrow"
        names[GCKeyCode.downArrow.rawValue] = "Down Arrow"
        names[GCKeyCode.leftArrow.rawValue] = "Left Arrow"
        names[GCKeyCode.rightArrow.rawValue] = "Right Arrow"
        names[GCKeyCode.leftShift.rawValue] = "Left Shift"
        names[GCKeyCode.rightShift.rawValue] = "Right Shift"
        names[GCKeyCode.leftControl.rawValue] = "Left Control"
        names[GCKeyCode.leftAlt.rawValue] = "Left Option"
        names[GCKeyCode.leftGUI.rawValue] = "Left Command"
        return names
    }()
}
