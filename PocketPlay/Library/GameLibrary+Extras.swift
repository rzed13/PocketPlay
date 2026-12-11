// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Favorites, per-game settings and ROM patches (GameExtras), and importing
/// folders and archives.
extension GameLibrary {
    // MARK: Import

    /// Imports what the player picked: game files, save files, folders (with
    /// everything in them) and .zip and .7z archives. Says what happened.
    func importItems(_ urls: [URL]) -> ImportSummary {
        var summary = ImportSummary()
        let fm = FileManager.default
        let scratch = incomingFolder.appendingPathComponent("Extract-\(UUID().uuidString)", isDirectory: true)
        try? fm.createDirectory(at: scratch, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: scratch) }
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if url.deletingLastPathComponent().standardizedFileURL.path == romsFolder.standardizedFileURL.path {
                // Tapped inside our own ROMs folder: the Files folder is looked at anyway.
                continue
            }
            GameFileFinder.walk(url, scratch: scratch, skip: { summary.skipped.append($0) }) { file, name in
                do {
                    if DeltaSave.isSaveFile(name) {
                        importPickedSave(file, name: name, into: &summary)
                        return
                    }
                    let count = games.count
                    let game = try importGame(file, move: false, title: (name as NSString).deletingPathExtension)
                    if games.count > count {
                        summary.imported.append(game.title)
                    } else {
                        summary.duplicates.append(game.title)
                    }
                } catch {
                    summary.skipped.append(error.localizedDescription)
                }
            }
        }
        save()
        refreshFilesFolder()
        fetchMissingArtwork()
        return summary
    }

    /// A save the player picked (a Delta export, a Delta Sync file, a .sav or .srm): given to the
    /// game it belongs to, found by Delta Sync's SHA-1 name or else by name. With none found it goes
    /// to the Files app's Saves folder, where the library asks which game it is for. A game's
    /// own save is never replaced without the player choosing (see `importSave`).
    func importPickedSave(_ file: URL, name: String, into summary: inout ImportSummary) {
        // A DeSmuME .dsv: the raw save is inside it, under the same name as a .sav.
        if (name as NSString).pathExtension.lowercased() == "dsv" {
            let fm = FileManager.default
            let folder = incomingFolder.appendingPathComponent("Dsv-\(UUID().uuidString)", isDirectory: true)
            defer { try? fm.removeItem(at: folder) }
            let stem = (name as NSString).deletingPathExtension
            let raw = folder.appendingPathComponent(Self.safeName(stem) + ".sav")
            do {
                try fm.createDirectory(at: folder, withIntermediateDirectories: true)
                try DeltaSave.rawSave(from: Data(contentsOf: file)).write(to: raw)
            } catch {
                summary.skipped.append("\(name): \(error.localizedDescription)")
                return
            }
            importPickedSave(raw, name: stem + ".sav", into: &summary)
            return
        }
        let size = (try? file.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0
        guard size > 0 else {
            summary.skipped.append("\(name): the save is empty")
            return
        }
        let game = deltaMatch(file, name: name)
        do {
            if let game {
                give(file, name: name, to: game, into: &summary)
            } else {
                let stem = DeltaSave.gameHash(inName: name).map { "Delta Save \($0.prefix(8))" }
                    ?? (name as NSString).deletingPathExtension
                try FileManager.default.createDirectory(at: savesFolder, withIntermediateDirectories: true)
                try FileManager.default.copyItem(at: file, to: unusedURL(in: savesFolder, named: Self.safeName(stem) + ".sav"))
                summary.savesUnmatched.append(name)
            }
        } catch {
            summary.skipped.append("\(name): \(error.localizedDescription)")
        }
    }

    /// An earlier version copied saves it couldn't match into the Files app's Saves folder
    /// ("Delta Save <hash>.sav", or the save's own name) to ask about them. Once the player has
    /// given that very save to a game, the copy is removed so it isn't asked about again.
    func removeLeftoverCopies(of file: URL) {
        let fm = FileManager.default
        guard let hash = try? FileHash.sha256(of: file) else { return }
        for name in (try? fm.contentsOfDirectory(atPath: savesFolder.path)) ?? [] where name.hasPrefix("Delta Save ") {
            let copy = savesFolder.appendingPathComponent(name)
            if (try? FileHash.sha256(of: copy)) == hash { try? fm.removeItem(at: copy) }
        }
        unmatchedSaves.removeAll { !fm.fileExists(atPath: $0.path) }
    }

    /// The game a save file belongs to: Delta Sync's SHA-1 in its name, else its name.
    func deltaMatch(_ file: URL, name: String) -> Game? {
        if let hash = DeltaSave.gameHash(inName: name) {
            if let game = game(sha1: hash) ?? DeltaSave.remembered(hash).flatMap({ game(sha1: $0) }) { return game }
        }
        return matchingGame(for: file)
    }

    /// Gives a game a save and records what happened (see `importSave` for when it asks first).
    func give(_ file: URL, name: String, to game: Game, into summary: inout ImportSummary) {
        do {
            let hadResume = stateSlots(game).contains(SaveStateStore.autoSlot)
            switch try importSave(file, into: game, move: false) {
            case .added:
                summary.savesAdded.append(game.title)
                if hadResume, !stateSlots(game).contains(SaveStateStore.autoSlot) { summary.resumeCleared.append(game.title) }
            case .same: summary.savesUnchanged.append(game.title)
            case .needsChoice: summary.savesToChoose.append(game.title)
            case .unavailable: summary.skipped.append("\(game.title): close the game, then import its save again")
            }
        } catch {
            summary.skipped.append("\(name): \(error.localizedDescription)")
        }
    }

    // MARK: Extras

    func extrasFolder(for game: Game) -> URL { statesFolderURL(for: game) }

    func extras(for game: Game) -> GameExtras {
        let folder = extrasFolder(for: game)
        // Checked by its contents, not its date: sync stamps a fetched file with the
        // date it was saved elsewhere, which can equal the date of the one it replaced.
        let data = try? Data(contentsOf: GameExtras.url(in: folder))
        if let cached = extrasCache[folder.path], cached.data == data { return cached.extras }
        let extras = data.flatMap { try? JSONDecoder().decode(GameExtras.self, from: $0) } ?? GameExtras()
        extrasCache[folder.path] = (data, extras)
        return extras
    }

    /// Changes a game's extras and writes them (they sync with the game).
    func updateExtras(of game: Game, _ change: (inout GameExtras) -> Void) {
        var extras = extras(for: game)
        let before = extras
        change(&extras)
        guard extras != before else { return }
        let folder = statesFolder(for: game)
        extras.save(to: folder)
        extrasCache[folder.path] = nil
        objectWillChange.send()
    }

    func isFavorite(_ game: Game) -> Bool { extras(for: game).favorite }

    func setFavorite(_ game: Game, _ favorite: Bool) {
        updateExtras(of: game) { $0.favorite = favorite }
    }

    var favoriteIDs: Set<UUID> { Set(games.filter { isFavorite($0) }.map(\.id)) }

    // MARK: Patches

    func patchURL(_ patch: GamePatch, of game: Game) -> URL {
        GameExtras.patchesURL(in: extrasFolder(for: game)).appendingPathComponent(patch.fileName)
    }

    /// Adds a patch file to a game, after checking it applies (and, for BPS and
    /// UPS, that it's for this version of the game).
    @discardableResult
    func addPatch(_ url: URL, to game: Game) throws -> GamePatch {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }
        let data = try Data(contentsOf: url)
        guard let format = ROMPatcher.format(of: data) else { throw ROMPatcher.PatchError.unknownFormat }
        _ = try ROMPatcher.apply(data, to: Data(contentsOf: romURL(for: game)))
        let patch = GamePatch(name: url.deletingPathExtension().lastPathComponent, format: format)
        let folder = GameExtras.patchesURL(in: statesFolder(for: game))
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try data.write(to: folder.appendingPathComponent(patch.fileName), options: .atomic)
        updateExtras(of: game) { $0.patches.append(patch) }
        return patch
    }

    /// Takes a patch off a game. Its own save, if it had one, goes to Sync Backups.
    /// Puts the patches in a new order; they're applied (and synced) in that order.
    func movePatches(of game: Game, from offsets: IndexSet, to destination: Int) {
        updateExtras(of: game) { extras in
            let moving = offsets.sorted().map { extras.patches[$0] }
            var rest = extras.patches.enumerated().filter { !offsets.contains($0.offset) }.map(\.element)
            let before = offsets.filter { $0 < destination }.count
            rest.insert(contentsOf: moving, at: min(destination - before, rest.count))
            extras.patches = rest
        }
    }

    func removePatch(_ patch: GamePatch, from game: Game) {
        let fm = FileManager.default
        let folder = GameExtras.patchesURL(in: extrasFolder(for: game))
        let save = folder.appendingPathComponent(patch.saveFileName)
        if fm.fileExists(atPath: save.path) {
            let backup = backupsFolder.appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Deleted",
                                                              isDirectory: true)
            try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
            try? fm.copyItem(at: save, to: backup.appendingPathComponent(GameLibrary.safeName("\(game.title) - \(patch.name)") + ".sav"))
            try? fm.removeItem(at: save)
        }
        try? fm.removeItem(at: folder.appendingPathComponent(patch.fileName))
        updateExtras(of: game) { $0.patches.removeAll { $0.id == patch.id } }
    }

    /// The game file and battery save to play: the game's own, or with its
    /// patches applied (in memory, written to a cache file; the game's file is
    /// never changed). A patch can ask for a save of its own.
    func launchFiles(for game: Game) throws -> (rom: URL, save: URL) {
        let extras = extras(for: game)
        let active = extras.activePatches
        guard !active.isEmpty else { return (romURL(for: game), saveURL(for: game)) }
        let folder = GameExtras.patchesURL(in: extrasFolder(for: game))
        let ext = (game.romFileName as NSString).pathExtension.lowercased()
        let name = ([game.sha1 ?? game.id.uuidString] + active.map(\.id.uuidString)).joined(separator: "-")
        let cache = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Patched", isDirectory: true)
        let patched = cache.appendingPathComponent("\(FileHash.sha256(Data(name.utf8)).prefix(24)).\(ext)")
        if !FileManager.default.fileExists(atPath: patched.path) {
            // Only one patched game is kept: they can be large.
            try? FileManager.default.removeItem(at: cache)
            try FileManager.default.createDirectory(at: cache, withIntermediateDirectories: true)
            var rom = try Data(contentsOf: romURL(for: game))
            for patch in active {
                rom = try ROMPatcher.apply(Data(contentsOf: folder.appendingPathComponent(patch.fileName)), to: rom)
            }
            try rom.write(to: patched, options: .atomic)
        }
        let save = extras.separateSavePatch.map { folder.appendingPathComponent($0.saveFileName) } ?? saveURL(for: game)
        return (patched, save)
    }
}
