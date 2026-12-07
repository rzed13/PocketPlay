// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import AVFoundation

/// How game sound shares the speaker with the rest of the phone.
///
/// - Follow Silent Mode: the ring/silent switch mutes the game.
/// - Mix With Other Audio: music apps keep playing under the game.
/// - Pause Other Audio: starting a game stops music apps.
/// Mix and Pause are opposites; with both off, other audio is lowered (ducked).
enum AudioSettings {
    static let followSilentKey = "audioFollowSilentMode"
    static let mixKey = "audioMixWithOthers"
    static let pauseOthersKey = "audioPauseOthers"

    static var followSilent: Bool { bool(followSilentKey, default: false) }
    static var mixWithOthers: Bool { bool(mixKey, default: false) }
    static var pauseOthers: Bool { bool(pauseOthersKey, default: true) }

    private static func bool(_ key: String, default value: Bool) -> Bool {
        UserDefaults.standard.object(forKey: key) as? Bool ?? value
    }

    static var category: AVAudioSession.Category {
        guard followSilent else { return .playback }
        // .ambient obeys the silent switch and always mixes; .soloAmbient obeys it and stops others.
        return mixWithOthers || !pauseOthers ? .ambient : .soloAmbient
    }

    static var options: AVAudioSession.CategoryOptions {
        guard category == .playback else { return [] }
        if mixWithOthers { return [.mixWithOthers] }
        if pauseOthers { return [] }
        return [.duckOthers]
    }

    /// Applies the current choices; safe to call while a game is playing.
    static func apply() {
        do {
            try AVAudioSession.sharedInstance().setCategory(category, mode: .default, options: options)
        } catch {
            print("[PocketPlay] setCategory failed: \(error)")
        }
    }

    /// Background play needs the .playback category: the others are silenced by iOS in the background.
    static var canPlayInBackground: Bool { category == .playback }
}
