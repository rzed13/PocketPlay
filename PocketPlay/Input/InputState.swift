// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import os

/// The buttons the app knows about. Raw values match EmuCore's key bits.
enum GameButton: CaseIterable, Hashable {
    case a, b, select, start, up, down, left, right, l, r, x, y

    var mask: UInt32 {
        switch self {
        case .a: return EmuKeyA.rawValue
        case .b: return EmuKeyB.rawValue
        case .select: return EmuKeySelect.rawValue
        case .start: return EmuKeyStart.rawValue
        case .up: return EmuKeyUp.rawValue
        case .down: return EmuKeyDown.rawValue
        case .left: return EmuKeyLeft.rawValue
        case .right: return EmuKeyRight.rawValue
        case .l: return EmuKeyL.rawValue
        case .r: return EmuKeyR.rawValue
        case .x: return EmuKeyX.rawValue
        case .y: return EmuKeyY.rawValue
        }
    }
}

/// Thread-safe pressed-button state. Touch controls and game controllers
/// each write their own source; the emulation thread reads the union.
final class InputState {
    enum Source: Int, CaseIterable { case touch, controller, keyboard }

    private var masks = [UInt32](repeating: 0, count: Source.allCases.count)
    private var lock = os_unfair_lock()

    func set(_ button: GameButton, pressed: Bool, source: Source) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        if pressed {
            masks[source.rawValue] |= button.mask
        } else {
            masks[source.rawValue] &= ~button.mask
        }
    }

    func setAll(_ buttons: Set<GameButton>, source: Source) {
        let mask = buttons.reduce(UInt32(0)) { $0 | $1.mask }
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        masks[source.rawValue] = mask
    }

    /// Where the touch screen is being touched, in its pixels (DS 0-255 x 0-191, 3DS 0-319 x 0-239).
    private var touch: (x: Int, y: Int)?

    var touchPoint: (x: Int, y: Int)? {
        get { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return touch }
        set { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; touch = newValue }
    }

    /// The 3DS circle pad, -1...1 on each axis (up is positive y), from each source.
    private var sticks = [SIMD2<Float>](repeating: .zero, count: Source.allCases.count)

    func setAnalog(_ value: SIMD2<Float>, source: Source) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        sticks[source.rawValue] = value
    }

    /// Whichever source is pushed furthest.
    var analog: SIMD2<Float> {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return sticks.max { ($0 * $0).sum() < ($1 * $1).sum() } ?? .zero
    }

    /// Rewind held, by each source (the on-screen button, a controller).
    private var rewinding = Set<Source>()

    func setRewinding(_ held: Bool, source: Source) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        if held { rewinding.insert(source) } else { rewinding.remove(source) }
    }

    var isRewinding: Bool {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return !rewinding.isEmpty
    }

    func clear() {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        rewinding.removeAll()
        for i in masks.indices { masks[i] = 0 }
        for i in sticks.indices { sticks[i] = .zero }
        touch = nil
    }

    var currentMask: UInt32 {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        var mask = masks.reduce(0, |)
        // Real hardware can't press opposite directions at once; some games crash if you do.
        if mask & GameButton.left.mask != 0 && mask & GameButton.right.mask != 0 {
            mask &= ~(GameButton.left.mask | GameButton.right.mask)
        }
        if mask & GameButton.up.mask != 0 && mask & GameButton.down.mask != 0 {
            mask &= ~(GameButton.up.mask | GameButton.down.mask)
        }
        return mask
    }
}
