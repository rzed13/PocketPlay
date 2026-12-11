// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import EmuCore
import UIKit

/// Owns the imported games.
///
/// Games, saves and states are kept privately, named by the game's SHA-1, the
/// way Delta keeps them, so a name never decides which game a file belongs to.
/// The app shows each game's title (renamable); the Files app shows its file name.
///
/// Private, in Application Support/Library:
///   library.json                    the game list
///   Store/Games/<sha1>.<ext>        game files
///   Store/Saves/<sha1>.sav          battery saves
///   Store/States/<sha1>/slot-N.ss   save states (+ .png thumbnail, .json note); slot 0 is the resume point
///   Artwork/<uuid>.png              box art
///
/// In the Files app (On My iPhone › PocketPlay), the same files under readable
/// names, as hard links (no extra space):
///   ROMs/<name>.<ext>   Saves/<name>.sav   States/<name>/slot-N.ss
/// Deleting there deletes nothing: the files come back. Games dropped into
/// ROMs/ and saves dropped anywhere in Saves/ are imported; a save is never
/// put over an existing one without asking. See FilesFolder.swift.
@MainActor
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [Game] = []
    /// Bumped whenever box art changes, so views reload it.
    @Published private(set) var artworkRevision = 0 {
        // Art changed on disk: drop decoded copies so they're read again.
        didSet { artworkCache.removeAll() }
    }
    /// Saves dropped into the Files app for games that already have a different
    /// save: waiting for the player to pick one.
    @Published var pendingSaveImports: [SaveImport] = []
    /// Saves dropped in the Files app that match no game by name: the library asks which game each is for.
    @Published var unmatchedSaves: [URL] = []
    /// Decoded covers kept in memory, so the library never blinks while
    /// images are re-read from disk when it redraws.
    private var artworkCache: [UUID: UIImage] = [:]
    /// Each game's extras as last read, with its file's contents (see GameLibrary+Extras).
    var extrasCache: [String: (data: Data?, extras: GameExtras)] = [:]
    private var artworkAttempted = Set<UUID>()

    enum ImportError: LocalizedError {
        case unsupportedFile(String)
        case notAGame(String)

        var errorDescription: String? {
            switch self {
            case .unsupportedFile(let name): return "\(name) isn't a .gb, .gbc, .gba, .sfc, .smc, .nds, .3ds, .cci, .cxi, .cia or .3dsx file."
            case .notAGame(let name): return "\(name) doesn't look like a playable game."
            }
        }
    }

    private var widgetRefresh: DispatchWorkItem?
    let root: URL       // private app data
    let documents: URL  // shown in the Files app
    // The Files app's folders.
    var romsFolder: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }
    var savesFolder: URL { documents.appendingPathComponent("Saves", isDirectory: true) }
    var statesFolder: URL { documents.appendingPathComponent("States", isDirectory: true) }
    /// Copies kept before sync, an import or a delete replaced or removed anything.
    var backupsFolder: URL { savesFolder.appendingPathComponent("Sync Backups", isDirectory: true) }
    // Private storage.
    var storeFolder: URL { root.appendingPathComponent("Store", isDirectory: true) }
    var storeGames: URL { storeFolder.appendingPathComponent("Games", isDirectory: true) }
    var storeSaves: URL { storeFolder.appendingPathComponent("Saves", isDirectory: true) }
    var storeStates: URL { storeFolder.appendingPathComponent("States", isDirectory: true) }
    /// Dropped saves waiting for the player's choice.
    var importsFolder: URL { storeFolder.appendingPathComponent("Imports", isDirectory: true) }
    var incomingFolder: URL { storeFolder.appendingPathComponent("Incoming", isDirectory: true) }
    /// Where earlier builds kept states, by game ID.
    var legacyStatesFolder: URL { root.appendingPathComponent("States", isDirectory: true) }
    var artworkFolder: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    var removedFolder: URL { root.appendingPathComponent("Removed", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("library.json") }
    var filesStateURL: URL { storeFolder.appendingPathComponent("files-folder.json") }
    /// False in tests: no box art lookups online.
    private let looksUpArtwork: Bool
    /// Records deleted here, for sync to delete everywhere.
    let deletions: PendingDeletions
    /// The Files app links last made, by path in Documents.
    var filesState = FilesFolderState()

    init(root: URL? = nil, documents: URL? = nil, deletions: PendingDeletions = .shared,
         looksUpArtwork: Bool = true, migrateNow: Bool = false) {
        let fm = FileManager.default
        self.root = root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        self.documents = documents ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        self.deletions = deletions
        self.looksUpArtwork = looksUpArtwork
        for folder in [self.root, romsFolder, savesFolder, statesFolder, artworkFolder,
                       storeGames, storeSaves, storeStates] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        load()
        filesState = FilesFolderState.load(from: filesStateURL)
        pendingSaveImports = SaveImport.load(from: importsFolder)
        migrateFromPrivateStorage()
        migrateLegacyStates()
        pruneRemoved()
        watchStateDeletes()
        if migrateNow {
            migrateToStore(hashes: Self.hashLegacyGames(games.filter { $0.sha1 == nil }.map { ($0.id, romsFolder.appendingPathComponent($0.romFileName)) }))
            refreshFilesFolder()
        } else {
            refreshFilesFolder()
            migrateInBackground()
        }
        fetchMissingArtwork()
    }

    // MARK: Paths

    private func ext(_ game: Game) -> String { (game.romFileName as NSString).pathExtension.lowercased() }
    /// The game file's name without its extension: its name in Saves/ and States/ in the Files app.
    func baseName(_ game: Game) -> String { (game.romFileName as NSString).deletingPathExtension }

    func romURL(for game: Game) -> URL {
        guard let sha1 = game.sha1 else { return romsFolder.appendingPathComponent(game.romFileName) }
        return storeGames.appendingPathComponent("\(sha1).\(ext(game))")
    }

    /// The battery save the emulator reads and writes.
    func saveURL(for game: Game) -> URL {
        guard let sha1 = game.sha1 else { return savesFolder.appendingPathComponent(baseName(game) + ".sav") }
        return storeSaves.appendingPathComponent(sha1 + ".sav")
    }

    /// The game's states. Created when asked for.
    func statesFolder(for game: Game) -> URL {
        let url = statesFolderURL(for: game)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    /// The same folder, without creating it.
    func statesFolderURL(for game: Game) -> URL {
        guard let sha1 = game.sha1 else { return statesFolder.appendingPathComponent(baseName(game), isDirectory: true) }
        return storeStates.appendingPathComponent(sha1, isDirectory: true)
    }

    func game(sha1: String) -> Game? { games.first { $0.sha1 == sha1 } }

    /// The records a game has in sync, as they're on this device now.
    func recordKeys(for game: Game) -> [RecordKey] {
        guard let sha1 = game.sha1 else { return [] }
        var keys: [RecordKey] = [.game(sha1), .save(sha1)]
        let folder = statesFolderURL(for: game)
        for slot in SaveStateStore.slotIDs(in: folder) {
            keys.append(.state(sha1, slot: slot))
        }
        if FileManager.default.fileExists(atPath: GameExtras.url(in: folder).path) { keys.append(.extras(sha1)) }
        return keys
    }

    // MARK: Import

    /// Copies files picked in the Files app into the library.
    /// Returns messages for files that couldn't be imported.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [String] {
        var problems: [String] = []
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            if url.deletingLastPathComponent().standardizedFileURL.path == romsFolder.standardizedFileURL.path {
                // Tapped inside our own ROMs folder: the Files folder is looked at anyway.
                continue
            }
            do {
                if DeltaSave.isSaveFile(url.lastPathComponent) {
                    var summary = ImportSummary()
                    importPickedSave(url, name: url.lastPathComponent, into: &summary)
                    problems += summary.skipped
                } else {
                    try importGame(url, move: false)
                }
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        save()
        refreshFilesFolder()
        fetchMissingArtwork()
        return problems
    }

    /// Adds a game file to the library under its SHA-1. One already in the
    /// library (under any name) isn't added twice. Returns the game.
    @discardableResult
    func importGame(_ url: URL, move: Bool, title: String? = nil) throws -> Game {
        let name = url.lastPathComponent
        guard let extensionPlatform = GamePlatform(fileExtension: url.pathExtension) else {
            throw ImportError.unsupportedFile(name)
        }
        let fm = FileManager.default
        try fm.createDirectory(at: incomingFolder, withIntermediateDirectories: true)
        let incoming = incomingFolder.appendingPathComponent(UUID().uuidString + "." + url.pathExtension.lowercased())
        if move { try fm.moveItem(at: url, to: incoming) } else { try fm.copyItem(at: url, to: incoming) }
        defer { try? fm.removeItem(at: incoming) }
        // Ask the core whether it can actually run this file.
        guard emu_detect_platform(incoming.path) != EmuPlatformUnknown else {
            if move { try? fm.moveItem(at: incoming, to: url) }
            throw ImportError.notAGame(name)
        }
        let sha1 = try FileHash.sha1(of: incoming)
        if let existing = game(sha1: sha1) { return existing }
        let platform = GamePlatform.detect(romURL: incoming) ?? extensionPlatform
        let base = url.deletingPathExtension().lastPathComponent
        let fileName = uniqueFileName(base: base, ext: url.pathExtension.lowercased())
        let game = Game(id: UUID(), title: title ?? base, platform: platform, romFileName: fileName,
                        dateAdded: Date(), lastPlayed: nil, sha1: sha1)
        try fm.moveItem(at: incoming, to: romURL(for: game))
        games.append(game)
        // Added again after being deleted: its delete no longer applies.
        deletions.remove([.game(sha1), .save(sha1)] + deletions.all.keys.filter { $0.gameID == sha1 && $0.kind == .state })
        save()
        return game
    }

    // MARK: Editing

    func markPlayed(_ game: Game) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].lastPlayed = Date()
        save()
    }

    /// Renames a game. Its files in the Files app (ROMs, Saves, States) take the
    /// new name too; with Sync Games on, so do its files on the other devices.
    func rename(_ game: Game, to title: String) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].title = title
        nameFiles(at: index)
        save()
        refreshFilesFolder()
    }

    /// A game kept in the store is shown in the Files app under its title.
    /// (One not moved to the store yet keeps its file's own name.)
    private func nameFiles(at index: Int) {
        let game = games[index]
        guard let sha1 = game.sha1 else { return }
        let ext = (game.romFileName as NSString).pathExtension
        let name = uniqueFileName(base: game.title, ext: ext, for: game.id, sha1: sha1)
        if name != game.romFileName { games[index].romFileName = name }
    }

    /// Deletes a game, its save and its states. Copies of the save and states
    /// go to Saves › Sync Backups first. With sync, it's deleted on every device.
    func delete(_ game: Game) {
        if DeletePolicy.deletesEverywhere { deletions.add(recordKeys(for: game)) }
        remove(game)
    }

    /// Whether the game has a battery save here (a blank one doesn't count).
    func hasSave(_ game: Game) -> Bool {
        let url = saveURL(for: game)
        return FileManager.default.fileExists(atPath: url.path) && !FileHash.isBlank(url)
    }

    /// Its save states' slots here.
    func stateSlots(_ game: Game) -> [Int] {
        let folder = statesFolderURL(for: game)
        return SaveStateStore.slotIDs(in: folder)
    }

    /// Deletes a game's battery save (a copy goes to Sync Backups first). With
    /// sync, it's deleted on every device, and can be restored for 30 days.
    func deleteSave(of game: Game) {
        let fm = FileManager.default
        let url = saveURL(for: game)
        guard fm.fileExists(atPath: url.path) else { return }
        let backup = deletedBackupFolder(for: game)
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        try? fm.copyItem(at: url, to: unusedURL(in: backup, named: baseName(game) + ".sav"))
        if DeletePolicy.deletesEverywhere, let sha1 = game.sha1 { deletions.add([.save(sha1)]) }
        try? fm.removeItem(at: url)
        refreshFilesFolder()
    }

    /// Deletes all of a game's save states, as `deleteSave` does its save.
    func deleteStates(of game: Game) {
        let fm = FileManager.default
        let folder = statesFolderURL(for: game)
        let slots = stateSlots(game)
        // The game's cheats, settings and patches live in the same folder: they stay.
        let kept: Set<String> = [CheatStore.fileName, GameExtras.fileName, GameExtras.patchesFolder]
        guard let names = try? fm.contentsOfDirectory(atPath: folder.path).filter({ !kept.contains($0) }),
              !names.isEmpty else { return }
        let backup = deletedBackupFolder(for: game).appendingPathComponent("States", isDirectory: true)
        try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
        for name in names { try? fm.copyItem(at: folder.appendingPathComponent(name), to: unusedURL(in: backup, named: name)) }
        if DeletePolicy.deletesEverywhere, let sha1 = game.sha1 { deletions.add(slots.map { .state(sha1, slot: $0) }) }
        for name in names { try? fm.removeItem(at: folder.appendingPathComponent(name)) }
        refreshFilesFolder()
    }

    private func deletedBackupFolder(for game: Game) -> URL {
        backupsFolder
            .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Deleted", isDirectory: true)
            .appendingPathComponent(Self.safeName(game.title), isDirectory: true)
    }

    /// Takes a game off this device: save and states to Sync Backups, then its files.
    func remove(_ game: Game) {
        let fm = FileManager.default
        let backup = backupsFolder
            .appendingPathComponent(SyncEngine.stampFormatter.string(from: Date()) + " Deleted", isDirectory: true)
            .appendingPathComponent(Self.safeName(game.title), isDirectory: true)
        let saveFile = saveURL(for: game)
        if fm.fileExists(atPath: saveFile.path) {
            try? fm.createDirectory(at: backup, withIntermediateDirectories: true)
            try? fm.copyItem(at: saveFile, to: backup.appendingPathComponent(baseName(game) + ".sav"))
        }
        let states = statesFolderURL(for: game)
        if let names = try? fm.contentsOfDirectory(atPath: states.path), !names.isEmpty {
            try? fm.createDirectory(at: backup.appendingPathComponent("States"), withIntermediateDirectories: true)
            for name in names { try? fm.copyItem(at: states.appendingPathComponent(name), to: backup.appendingPathComponent("States/\(name)")) }
        }
        if game.sha1 != nil {
            try? fm.removeItem(at: romURL(for: game))
            try? fm.removeItem(at: saveFile)
            try? fm.removeItem(at: states)
        }
        try? fm.removeItem(at: artworkURL(for: game))
        games.removeAll { $0.id == game.id }
        pendingSaveImports.removeAll { $0.gameID == game.sha1 }
        save()
        refreshFilesFolder()
    }

    /// A deleted save state is deleted on every device too.
    private func watchStateDeletes() {
        let store = storeStates.standardizedFileURL.path
        let deletions = self.deletions
        SaveStateStore.deleteObservers.append { folder, slot in
            guard DeletePolicy.deletesEverywhere,
                  folder.deletingLastPathComponent().standardizedFileURL.path == store else { return }
            deletions.add([.state(folder.lastPathComponent, slot: slot)])
        }
    }

    // MARK: Sync

    /// The library as sync sees it.
    func syncGames() -> [SyncGame] {
        games.compactMap { game in
            guard let sha1 = game.sha1 else { return nil }
            return SyncGame(sha1: sha1, title: game.title, platform: game.platform, fileName: game.romFileName,
                            romURL: romURL(for: game), saveURL: saveURL(for: game), statesFolder: statesFolderURL(for: game))
        }
    }

    /// Adds a game fetched by sync, named as on the device that sent it. Its
    /// save and states are keyed by its SHA-1, so they line up whatever its name.
    func addSyncedGame(sha1: String, from file: URL, metadata: [String: String]) throws {
        guard game(sha1: sha1) == nil else { return }
        let fileName = metadata["fileName"] ?? "\(sha1).\(file.pathExtension)"
        let ext = (fileName as NSString).pathExtension.lowercased()
        let platform = metadata["platform"].flatMap(GamePlatform.init(rawValue:))
            ?? GamePlatform(fileExtension: ext) ?? .gba
        let game = Game(id: UUID(), title: metadata["title"] ?? (fileName as NSString).deletingPathExtension,
                        platform: platform,
                        romFileName: uniqueFileName(base: (fileName as NSString).deletingPathExtension, ext: ext),
                        dateAdded: Date(), lastPlayed: nil, sha1: sha1)
        try FileManager.default.moveItem(at: file, to: romURL(for: game))
        games.append(game)
        save()
        refreshFilesFolder()
        fetchMissingArtwork()
    }

    func updateSyncedGame(sha1: String, metadata: [String: String]) {
        guard let index = games.firstIndex(where: { $0.sha1 == sha1 }), let title = metadata["title"],
              games[index].title != title else { return }
        games[index].title = title
        nameFiles(at: index)
        save()
        refreshFilesFolder()
    }

    /// A name the Files app (and iCloud Drive and Google Drive) accept.
    nonisolated static func safeName(_ name: String) -> String {
        var cleaned = name
        for character in ["/", ":", "\\", "?", "*", "\"", "<", ">", "|"] {
            cleaned = cleaned.replacingOccurrences(of: character, with: "-")
        }
        cleaned = cleaned.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: ".")))
        return cleaned.isEmpty ? "Game" : String(cleaned.prefix(200))
    }

    // MARK: Box art

    func artworkURL(for game: Game) -> URL { artworkFolder.appendingPathComponent("\(game.id.uuidString).png") }

    func artwork(for game: Game) -> UIImage? {
        if let cached = artworkCache[game.id] { return cached }
        guard let image = UIImage(contentsOfFile: artworkURL(for: game).path) else { return nil }
        let decoded = image.preparingForDisplay() ?? image
        artworkCache[game.id] = decoded
        return decoded
    }

    /// Games whose art the player removed: automatic lookups leave them alone.
    private static let removedArtworkKey = "artwork.removed"
    /// When a lookup last found nothing, by game: tried again after a week, not every launch.
    private static let artworkMissesKey = "artwork.misses"

    private func artworkRemoved(_ game: Game) -> Bool {
        (UserDefaults.standard.stringArray(forKey: Self.removedArtworkKey) ?? []).contains(game.id.uuidString)
    }

    private func setArtworkRemoved(_ removed: Bool, for game: Game) {
        var ids = Set(UserDefaults.standard.stringArray(forKey: Self.removedArtworkKey) ?? [])
        if removed { ids.insert(game.id.uuidString) } else { ids.remove(game.id.uuidString) }
        UserDefaults.standard.set(Array(ids).sorted(), forKey: Self.removedArtworkKey)
    }

    private func recentlyMissed(_ game: Game) -> Bool {
        let misses = UserDefaults.standard.dictionary(forKey: Self.artworkMissesKey) as? [String: Double] ?? [:]
        guard let when = misses[game.id.uuidString] else { return false }
        return Date().timeIntervalSince1970 - when < 7 * 24 * 3600
    }

    private func recordLookup(found: Bool, for game: Game) {
        var misses = UserDefaults.standard.dictionary(forKey: Self.artworkMissesKey) as? [String: Double] ?? [:]
        misses[game.id.uuidString] = found ? nil : Date().timeIntervalSince1970
        UserDefaults.standard.set(misses, forKey: Self.artworkMissesKey)
    }

    /// Looks up box art online for games that don't have any yet (once per launch each,
    /// and not for games whose art was removed or that found nothing in the last week).
    func fetchMissingArtwork() {
        guard looksUpArtwork else { return }
        let fm = FileManager.default
        for game in games where !artworkAttempted.contains(game.id) && !fm.fileExists(atPath: artworkURL(for: game).path)
            && !artworkRemoved(game) && !recentlyMissed(game) {
            artworkAttempted.insert(game.id)
            fetchArtwork(for: game, automatic: true)
        }
    }

    /// Looks up box art for one game. Asked for by the player, it also brings back art they removed.
    func fetchArtwork(for game: Game, automatic: Bool = false, completion: ((Bool) -> Void)? = nil) {
        let rom = romURL(for: game), title = game.title, platform = game.platform, destination = artworkURL(for: game)
        if !automatic { setArtworkRemoved(false, for: game) }
        Task {
            let ok = await ArtworkService.shared.fetchArtwork(romURL: rom, title: title, platform: platform,
                                                              destination: destination)
            recordLookup(found: ok, for: game)
            if ok { artworkRevision += 1 }
            completion?(ok)
        }
    }

    func setCustomArtwork(_ data: Data, for game: Game) {
        guard let image = UIImage(data: data), let png = image.pngData() else { return }
        try? png.write(to: artworkURL(for: game), options: .atomic)
        setArtworkRemoved(false, for: game)
        artworkRevision += 1
    }

    func removeArtwork(for game: Game) {
        try? FileManager.default.removeItem(at: artworkURL(for: game))
        setArtworkRemoved(true, for: game)
        artworkRevision += 1
    }

    // MARK: Names

    /// A file name for the Files app that no other game in the library has.
    /// A file name for a game: its title, and if another game here has that
    /// name, the start of its SHA-1 too ("Quest (a1b2c3).gb"), the same on every device.
    func uniqueFileName(base: String, ext: String, for id: UUID, sha1: String) -> String {
        let cleaned = Self.safeName(base)
        let taken = Set(games.filter { $0.id != id }.map { $0.romFileName.lowercased() })
        let plain = "\(cleaned).\(ext)"
        if !taken.contains(plain.lowercased()) { return plain }
        return uniqueFileName(base: "\(cleaned) (\(sha1.prefix(6)))", ext: ext)
    }

    func uniqueFileName(base: String, ext: String) -> String {
        let cleaned = Self.safeName(base)
        let taken = Set(games.map { $0.romFileName.lowercased() })
        var candidate = "\(cleaned).\(ext)"
        var n = 2
        while taken.contains(candidate.lowercased()) {
            candidate = "\(cleaned) (\(n)).\(ext)"
            n += 1
        }
        return candidate
    }

    // MARK: Moving to the new storage

    /// SHA-1 of each game file, worked out off the main thread (game files can be large).
    nonisolated static func hashLegacyGames(_ games: [(UUID, URL)]) -> [UUID: String] {
        var hashes: [UUID: String] = [:]
        for (id, url) in games {
            if let sha1 = try? FileHash.sha1(of: url) { hashes[id] = sha1 }
        }
        return hashes
    }

    private var migrating = false

    private func migrateInBackground() {
        let pending = games.filter { $0.sha1 == nil }.map { ($0.id, romsFolder.appendingPathComponent($0.romFileName)) }
        guard !pending.isEmpty, !migrating else { return }
        migrating = true
        Task.detached(priority: .userInitiated) {
            let hashes = Self.hashLegacyGames(pending)
            await MainActor.run {
                self.migrateToStore(hashes: hashes)
                self.migrating = false
                self.refreshFilesFolder()
            }
        }
    }

    /// Moves games from earlier builds (files named after the game, in the Files
    /// app folders) into the store, keyed by SHA-1. Nothing is copied: the store
    /// gets a hard link to the same file, and the Files app keeps showing it.
    /// Two entries for the same game file become one: the one with the newest
    /// save stays, and the other's save and states go to Sync Backups. A game
    /// that can't be moved stays as it was (playable) and is tried again next launch.
    func migrateToStore(hashes: [UUID: String]) {
        let fm = FileManager.default
        let pending = games.filter { $0.sha1 == nil }
        guard !pending.isEmpty else { return }
        var removedIDs = Set<UUID>()
        // A game whose file is gone can't be identified: it leaves the list; its save and states stay where they are.
        for game in pending where !fm.fileExists(atPath: romsFolder.appendingPathComponent(game.romFileName).path) {
            removedIDs.insert(game.id)
        }
        let groups = Dictionary(grouping: pending.filter { hashes[$0.id] != nil && !removedIDs.contains($0.id) },
                                by: { hashes[$0.id]! })
        let stamp = SyncEngine.stampFormatter.string(from: Date())
        for (sha1, group) in groups {
            let existing = game(sha1: sha1)
            // The one to keep: a game already moved, else the one with the newest save.
            let ordered = group.sorted { (newestSave(of: $0) ?? .distantPast) > (newestSave(of: $1) ?? .distantPast) }
            let keeper = existing == nil ? ordered.first : nil
            if let keeper {
                guard migrate(keeper, sha1: sha1) else { continue }
            }
            for duplicate in group where duplicate.id != keeper?.id {
                setAside(duplicate, in: backupsFolder.appendingPathComponent("\(stamp) Duplicates", isDirectory: true))
                removedIDs.insert(duplicate.id)
            }
        }
        games.removeAll { removedIDs.contains($0.id) }
        save()
    }

    private func newestSave(of game: Game) -> Date? {
        let save = savesFolder.appendingPathComponent(baseName(game) + ".sav")
        let states = statesFolder.appendingPathComponent(baseName(game), isDirectory: true)
        let dates = [modificationDate(of: save)] + ((try? FileManager.default.contentsOfDirectory(at: states, includingPropertiesForKeys: nil)) ?? []).map(modificationDate)
        return dates.compactMap { $0 }.max()
    }

    /// Links one game's file, save and states into the store.
    private func migrate(_ game: Game, sha1: String) -> Bool {
        let fm = FileManager.default
        var moved = game
        moved.sha1 = sha1
        var made: [URL] = []
        func link(_ from: URL, _ to: URL) throws {
            try fm.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            if fm.fileExists(atPath: to.path) { try fm.removeItem(at: to) }
            do {
                try fm.linkItem(at: from, to: to)
            } catch {
                try fm.copyItem(at: from, to: to)
                guard try FileHash.sha256(of: to) == FileHash.sha256(of: from) else {
                    throw CocoaError(.fileWriteUnknown)
                }
            }
            made.append(to)
        }
        do {
            let rom = romsFolder.appendingPathComponent(game.romFileName)
            try link(rom, romURL(for: moved))
            let save = savesFolder.appendingPathComponent(baseName(game) + ".sav")
            if fm.fileExists(atPath: save.path) { try link(save, saveURL(for: moved)) }
            let states = statesFolder.appendingPathComponent(baseName(game), isDirectory: true)
            for name in (try? fm.contentsOfDirectory(atPath: states.path)) ?? [] where name.hasPrefix("slot-") {
                try link(states.appendingPathComponent(name), statesFolderURL(for: moved).appendingPathComponent(name))
            }
            let quick = states.appendingPathComponent("quick-save.txt")
            if fm.fileExists(atPath: quick.path) {
                try link(quick, statesFolderURL(for: moved).appendingPathComponent("quick-save.txt"))
            }
        } catch {
            for url in made { try? fm.removeItem(at: url) }
            return false
        }
        if let index = games.firstIndex(where: { $0.id == game.id }) { games[index].sha1 = sha1 }
        // The Files app names are the links just made from: record them as ours.
        recordLegacyLinks(for: moved)
        return true
    }

    /// A second entry for a game already in the library: its save and states are
    /// moved to Sync Backups; its game file, the same bytes as the one kept, is removed.
    private func setAside(_ game: Game, in folder: URL) {
        let fm = FileManager.default
        let target = folder.appendingPathComponent(Self.safeName(game.romFileName), isDirectory: true)
        let save = savesFolder.appendingPathComponent(baseName(game) + ".sav")
        let states = statesFolder.appendingPathComponent(baseName(game), isDirectory: true)
        if fm.fileExists(atPath: save.path) || fm.fileExists(atPath: states.path) {
            try? fm.createDirectory(at: target, withIntermediateDirectories: true)
        }
        if fm.fileExists(atPath: save.path) { try? fm.moveItem(at: save, to: target.appendingPathComponent(save.lastPathComponent)) }
        if fm.fileExists(atPath: states.path) { try? fm.moveItem(at: states, to: target.appendingPathComponent("States")) }
        try? fm.removeItem(at: romsFolder.appendingPathComponent(game.romFileName))
        try? fm.removeItem(at: artworkURL(for: game))
    }

    // MARK: Older layouts

    /// Earlier builds kept games and saves in private storage under UUID names.
    /// Move them into the Files app folders with readable names (then into the store).
    private func migrateFromPrivateStorage() {
        let fm = FileManager.default
        let oldROMs = root.appendingPathComponent("ROMs", isDirectory: true)
        let oldSaves = root.appendingPathComponent("Saves", isDirectory: true)
        guard fm.fileExists(atPath: oldROMs.path) else { return }
        for index in games.indices where games[index].sha1 == nil {
            let game = games[index]
            let oldROM = oldROMs.appendingPathComponent(game.romFileName)
            guard fm.fileExists(atPath: oldROM.path) else { continue }
            let ext = (game.romFileName as NSString).pathExtension
            var newName = "\(Self.safeName(game.title)).\(ext)"
            var n = 2
            while fm.fileExists(atPath: romsFolder.appendingPathComponent(newName).path) {
                newName = "\(Self.safeName(game.title)) (\(n)).\(ext)"
                n += 1
            }
            do {
                try fm.moveItem(at: oldROM, to: romsFolder.appendingPathComponent(newName))
            } catch {
                continue
            }
            games[index].romFileName = newName
            let oldSave = oldSaves.appendingPathComponent("\(game.id.uuidString).sav")
            if fm.fileExists(atPath: oldSave.path) {
                try? fm.moveItem(at: oldSave, to: saveURL(for: games[index]))
            }
        }
        save()
        for folder in [oldROMs, oldSaves] where (try? fm.contentsOfDirectory(atPath: folder.path))?.isEmpty == true {
            try? fm.removeItem(at: folder)
        }
    }

    /// States an earlier build kept privately by game ID go to the game's states folder.
    private func migrateLegacyStates() {
        let fm = FileManager.default
        guard fm.fileExists(atPath: legacyStatesFolder.path) else { return }
        for game in games {
            let old = legacyStatesFolder.appendingPathComponent(game.id.uuidString, isDirectory: true)
            guard fm.fileExists(atPath: old.path) else { continue }
            let destination = statesFolder(for: game)
            for name in (try? fm.contentsOfDirectory(atPath: old.path)) ?? []
            where !fm.fileExists(atPath: destination.appendingPathComponent(name).path) {
                try? fm.moveItem(at: old.appendingPathComponent(name), to: destination.appendingPathComponent(name))
            }
            if (try? fm.contentsOfDirectory(atPath: old.path))?.isEmpty == true { try? fm.removeItem(at: old) }
        }
        if (try? fm.contentsOfDirectory(atPath: legacyStatesFolder.path))?.isEmpty == true {
            try? fm.removeItem(at: legacyStatesFolder)
        }
    }

    /// Box art kept by an earlier build for games deleted in the Files app goes after 30 days.
    private func pruneRemoved(now: Date = Date()) {
        let fm = FileManager.default
        guard let folders = try? fm.contentsOfDirectory(at: removedFolder, includingPropertiesForKeys: [.contentModificationDateKey])
        else { return }
        for folder in folders {
            let date = (try? folder.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate ?? .distantPast
            if now.timeIntervalSince(date) > 30 * 24 * 3600 { try? fm.removeItem(at: folder) }
        }
    }

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Game].self, from: data) else { return }
        games = decoded
    }

    func save() {
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? data.write(to: indexURL, options: .atomic)
        refreshWidget()
    }

    /// Brings the home-screen widget up to date, a moment after the last change.
    func refreshWidget() {
        widgetRefresh?.cancel()
        let games = self.games, folder = artworkFolder
        let work = DispatchWorkItem {
            WidgetShelf.update(games: games) { folder.appendingPathComponent("\($0.id.uuidString).png") }
        }
        widgetRefresh = work
        DispatchQueue.global(qos: .utility).asyncAfter(deadline: .now() + 1, execute: work)
    }
}
