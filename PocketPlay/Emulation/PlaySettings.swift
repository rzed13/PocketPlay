// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Settings › Gameplay › Automatic Save States: every few minutes of play, a
/// state is written and the last five kept (on this device only).
enum AutoStateSetting {
    static let key = "autoStates.enabled", intervalKey = "autoStates.minutes"
    static let intervals = [2, 5, 10]
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
    static var minutes: Int {
        let value = UserDefaults.standard.integer(forKey: intervalKey)
        return intervals.contains(value) ? value : 5
    }
}

/// Settings › Gameplay › Rewind.
enum RewindSetting {
    static let key = "rewind.enabled"
    static var isEnabled: Bool { UserDefaults.standard.bool(forKey: key) }
}

/// Settings › Gameplay › Screenshot Size: the console's own pixels, or 4x.
enum ScreenshotSetting {
    static let key = "screenshot.scale"
    static var scale: Int {
        let value = UserDefaults.standard.integer(forKey: key)
        return value == 1 ? 1 : 4
    }
}
