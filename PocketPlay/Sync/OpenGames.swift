// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Games whose battery save the emulator has open, by the save's file name
/// without extension (the game's SHA-1). Sync never replaces their files.
/// Thread-safe: sync checks it off the main thread.
final class OpenGames {
    static let shared = OpenGames()
    private let lock = NSLock()
    private var folders: Set<String> = []

    func insert(saveURL: URL) { lock.lock(); folders.insert(Self.name(saveURL)); lock.unlock() }
    func remove(saveURL: URL) { lock.lock(); folders.remove(Self.name(saveURL)); lock.unlock() }
    func contains(_ name: String) -> Bool { lock.lock(); defer { lock.unlock() }; return folders.contains(name) }

    static func name(_ saveURL: URL) -> String { saveURL.deletingPathExtension().lastPathComponent }
}
