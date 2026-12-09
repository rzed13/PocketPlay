// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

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

/// Lays each game's record out in the cloud as one folder:
///
///     PocketPlay Saves/<Game>/<Game>.sav
///     PocketPlay Saves/<Game>/States/slot-N.ss     (+ .png thumbnail, .json note), N = 1–8
///     PocketPlay Saves/<Game>/States/resume.ss     (+ .png, .json): the resume point
///     PocketPlay Saves/<Game>/manifest.json
///
/// "<Game>" is the name the battery save already has (the game file's name),
/// so it's the same on every device. On the iPhone nothing moves: battery
/// saves stay in Files › PocketPlay › Saves, and states in Files › PocketPlay
/// › States › <Game>, where the resume point is slot 0.
struct LibraryCatalog: SyncCatalog {
    /// Battery saves folder (flat, as the Files app shows it).
    let savesFolder: URL
    /// Each game's states folder, by game folder name.
    let stateFolders: [String: URL]
    /// Each game file's CRC-32, by game folder name, where it's known.
    let checksums: [String: String]

    init(savesFolder: URL, stateFolders: [String: URL], checksums: [String: String] = [:]) {
        self.savesFolder = savesFolder
        self.stateFolders = stateFolders
        self.checksums = checksums
    }

    @MainActor
    init(library: GameLibrary) {
        var folders: [String: URL] = [:], checksums: [String: String] = [:]
        for game in library.games {
            let folder = Self.gameFolder(forSave: library.saveURL(for: game))
            folders[folder] = library.statesFolderURL(for: game)
            checksums[folder] = game.romChecksum
        }
        self.init(savesFolder: library.savesFolder, stateFolders: folders, checksums: checksums)
    }

    static let syncedSlots = 0...8
    static let stateExtensions = ["ss", "png", "json"]

    static func gameFolder(forSave saveURL: URL) -> String {
        saveURL.deletingPathExtension().lastPathComponent
    }

    /// "States/resume.ss" for slot 0, "States/slot-3.png" and so on.
    static func path(slot: Int, extension ext: String) -> String {
        "States/" + (slot == SaveStateStore.autoSlot ? "resume" : "slot-\(slot)") + "." + ext
    }

    func games() -> [String] { Array(stateFolders.keys) }

    func localFiles(of game: String) -> [String: URL] {
        let fm = FileManager.default
        var files: [String: URL] = [:]
        let save = savesFolder.appendingPathComponent(game + ".sav")
        if fm.fileExists(atPath: save.path) { files[game + ".sav"] = save }
        guard let folder = stateFolders[game] else { return files }
        for slot in Self.syncedSlots {
            // A thumbnail or note without its state isn't part of the record.
            let state = folder.appendingPathComponent("slot-\(slot).ss")
            guard fm.fileExists(atPath: state.path) else { continue }
            for ext in Self.stateExtensions {
                let url = folder.appendingPathComponent("slot-\(slot).\(ext)")
                if fm.fileExists(atPath: url.path) { files[Self.path(slot: slot, extension: ext)] = url }
            }
        }
        return files
    }

    func localURL(of path: String, in game: String) -> URL? {
        if path == game + ".sav" { return savesFolder.appendingPathComponent(path) }
        let parts = path.split(separator: "/").map(String.init)
        guard parts.count == 2, parts[0] == "States", let folder = stateFolders[game] else { return nil }
        let ext = (parts[1] as NSString).pathExtension, stem = (parts[1] as NSString).deletingPathExtension
        guard Self.stateExtensions.contains(ext) else { return nil }
        let slot: Int
        if stem == "resume" {
            slot = SaveStateStore.autoSlot
        } else if stem.hasPrefix("slot-"), let number = Int(stem.dropFirst(5)), number != SaveStateStore.autoSlot,
                  Self.syncedSlots.contains(number) {
            slot = number
        } else {
            return nil
        }
        return folder.appendingPathComponent("slot-\(slot).\(ext)")
    }

    func isInUse(_ game: String) -> Bool { OpenGames.shared.contains(game) }

    func romChecksum(of game: String) -> String? { checksums[game] }
}
