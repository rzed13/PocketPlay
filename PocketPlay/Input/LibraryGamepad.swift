// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Combine
import Foundation
import GameController
import QuartzCore

/// What a game controller asks of the library.
enum LibraryCommand: Equatable {
    case move(dx: Int, dy: Int)
    /// A: play the highlighted game.
    case play
    /// B: stop searching, or let go of the highlight.
    case back
    /// Y: star or unstar it.
    case favorite
    /// X: its Game Settings.
    case info
    /// L and R: the page before or after.
    case page(Int)
}

/// Turns what's held on a controller into library commands: each press once, and
/// a held direction again after a pause, faster, like a keyboard's repeat.
struct LibraryGamepadReader {
    private(set) var held = Set<String>()
    private var directionSince: TimeInterval?
    private var lastRepeat: TimeInterval = 0
    static let repeatDelay: TimeInterval = 0.4
    static let repeatInterval: TimeInterval = 0.12

    private static let presses: [(ids: [String], command: LibraryCommand)] = [
        (["buttonA"], .play), (["buttonB"], .back), (["buttonY"], .favorite), (["buttonX"], .info),
        (["leftShoulder", "leftTrigger"], .page(-1)), (["rightShoulder", "rightTrigger"], .page(1)),
    ]

    static func direction(in pressed: Set<String>) -> (dx: Int, dy: Int)? {
        func any(_ way: String) -> Bool { pressed.contains("dpad.\(way)") || pressed.contains("leftStick.\(way)") }
        let dx = any("right") ? 1 : any("left") ? -1 : 0
        let dy = any("down") ? 1 : any("up") ? -1 : 0
        return dx == 0 && dy == 0 ? nil : (dx, dy)
    }

    /// The commands for the controller's state changing to `pressed` at `time`.
    mutating func update(_ pressed: Set<String>, at time: TimeInterval) -> [LibraryCommand] {
        var commands: [LibraryCommand] = []
        for (ids, command) in Self.presses where ids.contains(where: pressed.contains) && !ids.contains(where: held.contains) {
            commands.append(command)
        }
        let before = Self.direction(in: held), now = Self.direction(in: pressed)
        if let now {
            if before == nil || before! != now {
                commands.append(.move(dx: now.dx, dy: now.dy))
                directionSince = time
                lastRepeat = time
            }
        } else {
            directionSince = nil
        }
        held = pressed
        return commands
    }

    /// A held direction's repeat, if one is due at `time`.
    mutating func tick(at time: TimeInterval) -> LibraryCommand? {
        guard let since = directionSince, let direction = Self.direction(in: held),
              time - since >= Self.repeatDelay, time - lastRepeat >= Self.repeatInterval else { return nil }
        lastRepeat = time
        return .move(dx: direction.dx, dy: direction.dy)
    }
}

/// Moving through a grid of `count` tiles, `columns` across.
enum LibraryGrid {
    static func columns(width: CGFloat, minimum: CGFloat = 150, spacing: CGFloat = 16, padding: CGFloat = 16) -> Int {
        max(1, Int((width - 2 * padding + spacing) / (minimum + spacing)))
    }

    /// The tile reached from `index` (nil: nothing highlighted yet, which lands on the first).
    static func move(from index: Int?, dx: Int, dy: Int, count: Int, columns: Int) -> Int? {
        guard count > 0 else { return nil }
        guard let index else { return 0 }
        var next = index + dx + dy * max(columns, 1)
        if dy > 0, next >= count {
            // Down from a row above a short last row lands on its last tile.
            let lastRowStart = (count - 1) / columns * columns
            next = index >= lastRowStart ? index : count - 1
        }
        if dy < 0, next < 0 { next = index }
        return min(max(next, 0), count - 1)
    }
}

/// Listens to game controllers while the library is on screen. A game takes the
/// controllers over when it opens; the library takes them back when it shows again.
@MainActor
final class LibraryGamepad: ObservableObject {
    /// A controller is connected: tiles show a highlight that it moves.
    @Published private(set) var connected = false
    var onCommand: ((LibraryCommand) -> Void)?

    private var reader = LibraryGamepadReader()
    private var timer: Timer?
    private var observers: [NSObjectProtocol] = []

    /// Only while nothing covers the library (a game, Settings, a sheet).
    var isActive = false {
        didSet {
            guard isActive != oldValue else { return }
            if isActive { attachAll() } else { detachAll() }
        }
    }

    init() {
        let center = NotificationCenter.default
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                Task { @MainActor in
                    guard let self else { return }
                    self.refresh()
                    if self.isActive { self.attachAll() }
                }
            })
        }
        refresh()
    }

    deinit { observers.forEach { NotificationCenter.default.removeObserver($0) } }

    private func refresh() {
        connected = GCController.controllers().contains { $0.extendedGamepad != nil }
    }

    private func attachAll() {
        refresh()
        reader = LibraryGamepadReader()
        for controller in GCController.controllers() {
            guard let pad = controller.extendedGamepad else { continue }
            pad.valueChangedHandler = { [weak self] pad, _ in
                let pressed = ControllerInputs.pressed(on: pad)
                Task { @MainActor in self?.handle(pressed) }
            }
        }
        timer?.invalidate()
        timer = Timer.scheduledTimer(withTimeInterval: 0.03, repeats: true) { [weak self] _ in
            Task { @MainActor in
                guard let self, let command = self.reader.tick(at: CACurrentMediaTime()) else { return }
                self.onCommand?(command)
            }
        }
    }

    private func detachAll() {
        timer?.invalidate()
        timer = nil
        // Leave the handlers: the game (or Settings) sets its own.
    }

    private func handle(_ pressed: Set<String>) {
        guard isActive else { return }
        for command in reader.update(pressed, at: CACurrentMediaTime()) { onCommand?(command) }
    }
}
