// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// Games whose battery save the emulator has open, by game folder name.
/// Sync never replaces their files. Thread-safe: sync checks it off the main thread.
final class OpenGames {
    static let shared = OpenGames()
    private let lock = NSLock()
    private var folders: Set<String> = []

    func insert(saveURL: URL) { lock.lock(); folders.insert(LibraryCatalog.gameFolder(forSave: saveURL)); lock.unlock() }
    func remove(saveURL: URL) { lock.lock(); folders.remove(LibraryCatalog.gameFolder(forSave: saveURL)); lock.unlock() }
    func contains(_ folder: String) -> Bool { lock.lock(); defer { lock.unlock() }; return folders.contains(folder) }
}

/// Lays the library's files out in the cloud one folder per game:
///
///     PocketPlay Saves/<Game>/<Game>.sav
///     PocketPlay Saves/<Game>/States/slot-N.ss   (+ slot-N.png, slot-N.json)
///
/// "<Game>" is the name the battery save already has (the game file's name),
/// so it's the same on every device. On the iPhone nothing moves: battery
/// saves stay in Files › PocketPlay › Saves, and states stay in the app's
/// private storage. Only manual slots 1–8 sync; the automatic resume slot
/// stays on this device.
struct LibraryCatalog: SyncCatalog {
    /// Battery saves folder (flat, as the Files app shows it).
    let savesFolder: URL
    /// Each game's states folder, by game folder name.
    let stateFolders: [String: URL]

    init(savesFolder: URL, stateFolders: [String: URL]) {
        self.savesFolder = savesFolder
        self.stateFolders = stateFolders
    }

    @MainActor
    init(library: GameLibrary) {
        var folders: [String: URL] = [:]
        for game in library.games {
            let name = library.saveURL(for: game).deletingPathExtension().lastPathComponent
            folders[name] = library.statesFolder(for: game)
        }
        self.init(savesFolder: library.savesFolder, stateFolders: folders)
    }

    static let syncedSlots = 1...8

    static func gameFolder(forSave saveURL: URL) -> String {
        saveURL.deletingPathExtension().lastPathComponent
    }

    func localItems() -> [String: URL] {
        let fm = FileManager.default
        var items: [String: URL] = [:]
        let saves = (try? fm.contentsOfDirectory(at: savesFolder, includingPropertiesForKeys: nil,
                                                 options: [.skipsHiddenFiles])) ?? []
        for url in saves where url.pathExtension.lowercased() == "sav" {
            let game = url.deletingPathExtension().lastPathComponent
            items["\(game)/\(game).sav"] = url
        }
        for (game, folder) in stateFolders {
            for slot in Self.syncedSlots {
                let url = folder.appendingPathComponent("slot-\(slot).ss")
                if fm.fileExists(atPath: url.path) { items["\(game)/States/slot-\(slot).ss"] = url }
            }
        }
        return items
    }

    func localURL(forKey key: String) -> URL? {
        let parts = key.split(separator: "/").map(String.init)
        if parts.count == 2, parts[1] == parts[0] + ".sav" {
            // A save for a game that isn't here yet is kept, ready for when it's added.
            return savesFolder.appendingPathComponent(parts[1])
        }
        if parts.count == 3, parts[1] == "States", let slot = Self.slot(in: parts[2]) {
            return stateFolders[parts[0]]?.appendingPathComponent("slot-\(slot).ss")
        }
        return nil
    }

    func isSyncable(_ key: String) -> Bool {
        let parts = key.split(separator: "/").map(String.init)
        if parts.count == 2 { return parts[1] == parts[0] + ".sav" }
        if parts.count == 3 { return parts[1] == "States" && Self.slot(in: parts[2]) != nil }
        return false
    }

    func isInUse(_ key: String) -> Bool {
        OpenGames.shared.contains(SaveSyncEngine.gameFolder(of: key))
    }

    /// N for "slot-N.ss" when N is a synced slot.
    private static func slot(in fileName: String) -> Int? {
        guard fileName.hasPrefix("slot-"), fileName.hasSuffix(".ss"),
              let number = Int(fileName.dropFirst(5).dropLast(3)), syncedSlots.contains(number) else { return nil }
        return number
    }
}
