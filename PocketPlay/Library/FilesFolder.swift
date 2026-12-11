// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

// The Files app (On My iPhone › PocketPlay) shows the library's files under
// readable names: hard links to the stored files, so they take no extra space
// and always show what the app has.
//
// The Files app is never what decides what a game's save is:
// - Deleting a link there deletes nothing; it's made again.
// - A game file dropped into ROMs/ is imported (once, whatever it's called).
// - A save dropped anywhere in Saves/ (also inside a copied cloud folder, or a
//   "Saves 2" copy) is matched to its game by name. A game with no save takes
//   it; a game with a different save keeps its own until the player chooses.
//   The dropped file goes to Saves › Sync Backups either way.

/// The links last made in the Files app folders.
struct FilesFolderState: Codable, Equatable {
    /// File identity (inode) of each link, by path relative to Documents.
    var links: [String: UInt64] = [:]

    static func load(from url: URL) -> FilesFolderState {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode(FilesFolderState.self, from: $0) } ?? FilesFolderState()
    }

    func save(to url: URL) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? JSONEncoder().encode(self).write(to: url, options: .atomic)
    }
}

/// A save dropped into the Files app for a game that has a different save.
struct SaveImport: Codable, Identifiable, Equatable {
    var gameID: String
    var title: String
    var droppedName: String
    var droppedAt: Date
    var id: String { gameID }

    static func load(from folder: URL) -> [SaveImport] {
        (try? Data(contentsOf: folder.appendingPathComponent("pending.json")))
            .flatMap { try? JSONDecoder().decode([SaveImport].self, from: $0) } ?? []
    }

    static func save(_ imports: [SaveImport], to folder: URL) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? JSONEncoder().encode(imports).write(to: folder.appendingPathComponent("pending.json"), options: .atomic)
    }
}

extension GameLibrary {
    nonisolated static func inode(_ url: URL) -> UInt64? {
        (try? FileManager.default.attributesOfItem(atPath: url.path))?[.systemFileNumber] as? UInt64
    }

    private func relative(_ url: URL) -> String {
        let base = documents.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        let parts = url.standardizedFileURL.resolvingSymlinksInPath().pathComponents
        return parts.dropFirst(base.count).joined(separator: "/")
    }

    /// Imports what was dropped into the Files app folders and makes the links again.
    func refreshFilesFolder() {
        importDroppedGames()
        importDroppedSaves()
        var kept = Set<String>()
        for game in games where game.sha1 != nil {
            link(romURL(for: game), at: romsFolder.appendingPathComponent(game.romFileName), kept: &kept)
            link(saveURL(for: game), at: savesFolder.appendingPathComponent(baseName(game) + ".sav"), kept: &kept)
            let states = statesFolderURL(for: game)
            for name in (try? FileManager.default.contentsOfDirectory(atPath: states.path)) ?? [] where name.hasPrefix("slot-") {
                link(states.appendingPathComponent(name),
                     at: statesFolder.appendingPathComponent(baseName(game), isDirectory: true).appendingPathComponent(name),
                     kept: &kept)
            }
        }
        // Links to files that are gone (a deleted game or state): removed, if still ours.
        let fm = FileManager.default
        for (path, inode) in filesState.links where !kept.contains(path) {
            let url = documents.appendingPathComponent(path)
            if Self.inode(url) == inode { try? fm.removeItem(at: url) }
            filesState.links[path] = nil
            let folder = url.deletingLastPathComponent()
            if folder.deletingLastPathComponent().standardizedFileURL.path == statesFolder.standardizedFileURL.path,
               (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
                try? fm.removeItem(at: folder)
            }
        }
        filesState.save(to: filesStateURL)
    }

    /// Makes `mirror` a link to `file`, unless something the player put there is in the way.
    private func link(_ file: URL, at mirror: URL, kept: inout Set<String>) {
        let fm = FileManager.default
        guard let inode = Self.inode(file) else { return }
        let path = relative(mirror)
        if let there = Self.inode(mirror) {
            if there == inode {
                filesState.links[path] = inode
                kept.insert(path)
                return
            }
            // Our earlier link, to a file since replaced (by sync, or the emulator): made again.
            guard filesState.links[path] == there else { return }
            try? fm.removeItem(at: mirror)
        }
        try? fm.createDirectory(at: mirror.deletingLastPathComponent(), withIntermediateDirectories: true)
        if (try? fm.linkItem(at: file, to: mirror)) != nil {
            filesState.links[path] = inode
            kept.insert(path)
        }
    }

    /// After moving to the store, the old files are the Files app's links.
    func recordLegacyLinks(for game: Game) {
        let pairs: [(URL, URL)] = [(romURL(for: game), romsFolder.appendingPathComponent(game.romFileName)),
                                   (saveURL(for: game), savesFolder.appendingPathComponent(baseName(game) + ".sav"))]
        for (file, mirror) in pairs {
            if let inode = Self.inode(file), Self.inode(mirror) == inode { filesState.links[relative(mirror)] = inode }
        }
        let states = statesFolderURL(for: game)
        for name in (try? FileManager.default.contentsOfDirectory(atPath: states.path)) ?? [] where name.hasPrefix("slot-") {
            let mirror = statesFolder.appendingPathComponent(baseName(game), isDirectory: true).appendingPathComponent(name)
            if let inode = Self.inode(states.appendingPathComponent(name)), Self.inode(mirror) == inode {
                filesState.links[relative(mirror)] = inode
            }
        }
        filesState.save(to: filesStateURL)
    }

    // MARK: Games dropped into ROMs/

    private func importDroppedGames() {
        let fm = FileManager.default
        let ours = Set(games.compactMap { Self.inode(romURL(for: $0)) })
        guard let names = try? fm.contentsOfDirectory(atPath: romsFolder.path) else { return }
        var added = false
        for name in names.sorted() where !name.hasPrefix(".") {
            let url = romsFolder.appendingPathComponent(name)
            var isFolder: ObjCBool = false
            guard fm.fileExists(atPath: url.path, isDirectory: &isFolder), !isFolder.boolValue,
                  GamePlatform(fileExtension: url.pathExtension) != nil,
                  let inode = Self.inode(url), !ours.contains(inode) else { continue }
            // A game from an earlier build not moved to the store yet.
            if games.contains(where: { $0.sha1 == nil && $0.romFileName == name }) { continue }
            if filesState.links[relative(url)] == inode { continue }
            if (try? importGame(url, move: true)) != nil { added = true }
        }
        if added {
            save()
            fetchMissingArtwork()
        }
    }

    // MARK: Saves dropped into Saves/

    /// Every .sav under Saves/ (and "Saves 2"-style copies) that isn't one of ours.
    private func droppedSaves() -> [URL] {
        let fm = FileManager.default
        var roots = [savesFolder]
        for name in (try? fm.contentsOfDirectory(atPath: documents.path)) ?? [] where name.hasPrefix("Saves ") {
            roots.append(documents.appendingPathComponent(name, isDirectory: true))
        }
        let backups = backupsFolder.standardizedFileURL.path
        let ours = Set(games.compactMap { Self.inode(saveURL(for: $0)) })
        var found: [URL] = []
        for root in roots {
            guard let walker = fm.enumerator(at: root, includingPropertiesForKeys: [.isDirectoryKey]) else { continue }
            for case let url as URL in walker {
                if url.standardizedFileURL.path.hasPrefix(backups) { walker.skipDescendants(); continue }
                guard Self.saveExtensions.contains(url.pathExtension.lowercased()), let inode = Self.inode(url), !ours.contains(inode),
                      filesState.links[relative(url)] != inode else { continue }
                found.append(url)
            }
        }
        return found.sorted { $0.path < $1.path }
    }

    /// Battery saves as PocketPlay, Delta, mGBA and melonDS (.sav) and RetroArch (.srm) write them.
    nonisolated static let saveExtensions: Set<String> = ["sav", "srm"]

    private func importDroppedSaves() {
        var unmatched: [URL] = []
        for url in droppedSaves() {
            guard let game = matchingGame(for: url) else {
                unmatched.append(url)
                continue
            }
            try? importSave(url, into: game, move: true)
        }
        // Never left lying unnoticed: the library asks which game each is for.
        if unmatchedSaves != unmatched { unmatchedSaves = unmatched }
    }

    /// "Pokemon Red 2", "Pokemon Red (2)" and "Pokemon Red [1a2b3c4d]" are all "pokemon red".
    nonisolated static func normalizedName(_ name: String) -> String {
        var result = name.lowercased().trimmingCharacters(in: .whitespaces)
        for pattern in [#" \[[0-9a-f]{8}\]$"#, #" \(\d+\)$"#, #" \d+$"#] {
            if let range = result.range(of: pattern, options: .regularExpression) { result.removeSubrange(range) }
        }
        return result.trimmingCharacters(in: .whitespaces)
    }

    /// Looser still: "Pokémon - Platinum Version (USA) [!]" is "pokemonplatinumversion".
    /// Tags in brackets, accents, case, spaces and punctuation don't count.
    nonisolated static func looseName(_ name: String) -> String {
        var result = normalizedName(name)
        while let range = result.range(of: #"\s*[\(\[][^\)\]]*[\)\]]\s*$"#, options: .regularExpression) {
            result.removeSubrange(range)
        }
        result = result.folding(options: [.diacriticInsensitive, .caseInsensitive, .widthInsensitive], locale: nil)
        let kept = result.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }
        return normalizedName(String(String.UnicodeScalarView(kept)))
    }

    /// The one game a dropped save is named after (its own name, or the folder
    /// it's in, as in the cloud's folder layout), or nil.
    func matchingGame(for url: URL) -> Game? {
        var names = [Self.normalizedName(url.deletingPathExtension().lastPathComponent)]
        let parent = url.deletingLastPathComponent()
        if parent.standardizedFileURL.path != savesFolder.standardizedFileURL.path,
           !parent.lastPathComponent.hasPrefix("Saves") {
            names.append(Self.normalizedName(parent.lastPathComponent))
        }
        for name in names {
            let matches = games.filter {
                $0.sha1 != nil && (Self.normalizedName(baseName($0)) == name || Self.normalizedName($0.title) == name)
            }
            if matches.count == 1 { return matches[0] }
        }
        // Then loosely: region tags, accents and punctuation aside. Still exactly one game.
        for name in names.map(Self.looseName) where !name.isEmpty {
            let matches = games.filter {
                $0.sha1 != nil && (Self.looseName(baseName($0)) == name || Self.looseName($0.title) == name)
            }
            if matches.count == 1 { return matches[0] }
        }
        return nil
    }

    /// A dropped save the player said is for `game`.
    func assignSave(_ url: URL, to game: Game) {
        try? importSave(url, into: game, move: true)
        refreshFilesFolder()
    }

    /// A save picked with Import: matched to its game by name.
    func importSave(_ url: URL, move: Bool) throws {
        guard let game = matchingGame(for: url) else {
            throw SyncError.server("\(url.lastPathComponent) doesn't match the name of a game in the library. Name it like the game's file and try again.")
        }
        try importSave(url, into: game, move: move)
    }

    /// Takes a dropped save for a game: used if the game has none (or only a
    /// blank one), skipped if it's the same, otherwise kept aside for the player
    /// to choose. A copied cloud folder's states fill empty slots.
    @discardableResult
    func importSave(_ url: URL, into game: Game, move: Bool) throws -> SaveImportOutcome {
        guard let sha1 = game.sha1 else { return .unavailable }
        var outcome = SaveImportOutcome.same
        let fm = FileManager.default
        let processed = backupsFolder
            .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Imported", isDirectory: true)
            .appendingPathComponent(Self.safeName(game.title), isDirectory: true)
        let current = saveURL(for: game)
        let hasSave = fm.fileExists(atPath: current.path) && !FileHash.isBlank(current)
        if !hasSave {
            guard !OpenGames.shared.contains(sha1) else { return .unavailable }
            if fm.fileExists(atPath: current.path) {
                try fm.createDirectory(at: processed, withIntermediateDirectories: true)
                try fm.copyItem(at: current, to: unusedURL(in: processed, named: "Blank - " + baseName(game) + ".sav"))
            }
            try replaceFile(at: current, with: url)
            guard try FileHash.sha256(of: current) == FileHash.sha256(of: url) else {
                throw SyncError.server("The save couldn't be copied.")
            }
            outcome = .added
            clearStates(of: game, backupTo: processed)
        } else if try FileHash.sha256(of: current) != FileHash.sha256(of: url) {
            try fm.createDirectory(at: importsFolder, withIntermediateDirectories: true)
            try replaceFile(at: importsFolder.appendingPathComponent(sha1 + ".sav"), with: url)
            pendingSaveImports.removeAll { $0.gameID == sha1 }
            pendingSaveImports.append(SaveImport(gameID: sha1, title: game.title, droppedName: url.lastPathComponent,
                                                 droppedAt: Date()))
            SaveImport.save(pendingSaveImports, to: importsFolder)
            outcome = .needsChoice
        }
        // A copy of a cloud folder ("<Game>/<Game>.sav" with States/ beside it) brings its states.
        let parent = url.deletingLastPathComponent()
        let isGameFolder = parent.standardizedFileURL.path != savesFolder.standardizedFileURL.path
            && !parent.lastPathComponent.hasPrefix("Saves")
        if isGameFolder { importStates(from: parent.appendingPathComponent("States", isDirectory: true), into: game) }
        guard move else { return outcome }
        try fm.createDirectory(at: processed, withIntermediateDirectories: true)
        let moving = isGameFolder ? parent : url
        try fm.moveItem(at: moving, to: unusedURL(in: processed, named: moving.lastPathComponent))
        // An emptied "Saves 2" copy goes too.
        let holder = moving.deletingLastPathComponent()
        if holder.lastPathComponent.hasPrefix("Saves "), (try? fm.contentsOfDirectory(atPath: holder.path))?
            .allSatisfy({ $0.hasPrefix(".") }) == true {
            try? fm.removeItem(at: holder)
        }
        return outcome
    }

    /// States from a cloud folder copy ("resume.ss", "slot-3.ss"…) go into the game's empty slots.
    private func importStates(from folder: URL, into game: Game) {
        let fm = FileManager.default
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path) else { return }
        let destination = statesFolder(for: game)
        for name in names where (name as NSString).pathExtension == "ss" {
            let stem = (name as NSString).deletingPathExtension
            let slot: Int
            if stem == "resume" { slot = SaveStateStore.autoSlot }
            else if stem.hasPrefix("slot-"), let n = Int(stem.dropFirst(5)), n >= 0 { slot = n }
            else { continue }
            guard !fm.fileExists(atPath: destination.appendingPathComponent("slot-\(slot).ss").path) else { continue }
            for ext in ["ss", "png", "json"] {
                let from = folder.appendingPathComponent("\(stem).\(ext)")
                if fm.fileExists(atPath: from.path) {
                    try? fm.copyItem(at: from, to: destination.appendingPathComponent("slot-\(slot).\(ext)"))
                }
            }
        }
    }

    /// A save brought in from elsewhere starts the game afresh: its resume point holds the memory of
    /// the old save (left alone, the game would play on from there and write that over the new save),
    /// and its save states belong to the old one too. So all of the game's states, the resume point
    /// included, are set aside: a copy of each goes to Sync Backups (not erased), and sync is told to
    /// delete them everywhere so the cloud's copies can't come back. Cheats, settings and patches
    /// stay. Returns how many states there were.
    @discardableResult
    func clearStates(of game: Game, backupTo folder: URL) -> Int {
        let fm = FileManager.default
        let states = statesFolderURL(for: game)
        let slots = stateSlots(game)
        let names = ((try? fm.contentsOfDirectory(atPath: states.path)) ?? []).filter { $0.hasPrefix("slot-") }
        guard !names.isEmpty, let sha1 = game.sha1 else { return 0 }
        let backup = folder.appendingPathComponent("Save States", isDirectory: true)
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for name in names {
            try? fm.copyItem(at: states.appendingPathComponent(name), to: unusedURL(in: backup, named: name))
            try? fm.removeItem(at: states.appendingPathComponent(name))
        }
        // Always told to sync, whatever Settings says about deleting everywhere.
        deletions.add(slots.map { .state(sha1, slot: $0) })
        refreshFilesFolder()
        return slots.count
    }

    /// The player's choice for a dropped save. Returns false if the game is open.
    @discardableResult
    func resolveImport(_ pending: SaveImport, useImported: Bool) -> Bool {
        guard !OpenGames.shared.contains(pending.gameID) else { return false }
        let fm = FileManager.default
        let imported = importsFolder.appendingPathComponent(pending.gameID + ".sav")
        if useImported, let game = game(sha1: pending.gameID), fm.fileExists(atPath: imported.path) {
            let current = saveURL(for: game)
            if fm.fileExists(atPath: current.path) {
                let folder = backupsFolder
                    .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Imported", isDirectory: true)
                    .appendingPathComponent(Self.safeName(game.title), isDirectory: true)
                try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try? fm.copyItem(at: current, to: unusedURL(in: folder, named: "Replaced - " + baseName(game) + ".sav"))
            }
            guard (try? replaceFile(at: current, with: imported)) != nil else { return false }
            clearStates(of: game, backupTo: backupsFolder
                .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Imported", isDirectory: true)
                .appendingPathComponent(Self.safeName(game.title), isDirectory: true))
        }
        // The save that isn't used is kept in Sync Backups, as the one that was replaced is.
        if !useImported, let game = game(sha1: pending.gameID), fm.fileExists(atPath: imported.path) {
            let folder = backupsFolder
                .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Imported", isDirectory: true)
                .appendingPathComponent(Self.safeName(game.title), isDirectory: true)
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try? fm.copyItem(at: imported, to: unusedURL(in: folder, named: "Not used - " + baseName(game) + ".sav"))
        }
        try? fm.removeItem(at: imported)
        pendingSaveImports.removeAll { $0.gameID == pending.gameID }
        SaveImport.save(pendingSaveImports, to: importsFolder)
        refreshFilesFolder()
        return true
    }
}
