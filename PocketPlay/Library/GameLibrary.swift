// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import EmuCore
import UIKit

/// Owns the imported games.
///
/// Visible in the Files app under On My iPhone > PocketPlay, so games can be
/// added and saves copied out to other devices or emulators:
///   Documents/ROMs/<Title>.<ext>   the game files
///   Documents/Saves/<Title>.sav    battery saves, same name as the game
/// Private, in Application Support/Library:
///   States/<uuid>/slot-N.ss        save states, with slot-N.png thumbnails
///   library.json                   the game list
@MainActor
final class GameLibrary: ObservableObject {
    @Published private(set) var games: [Game] = []
    /// Bumped whenever box art changes, so views reload it.
    @Published private(set) var artworkRevision = 0 {
        // Art changed on disk: drop decoded copies so they're read again.
        didSet { artworkCache.removeAll() }
    }
    /// Decoded covers kept in memory, so the library never blinks while
    /// images are re-read from disk when it redraws.
    private var artworkCache: [UUID: UIImage] = [:]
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

    let root: URL       // private app data
    let documents: URL  // shown in the Files app
    var romsFolder: URL { documents.appendingPathComponent("ROMs", isDirectory: true) }
    var savesFolder: URL { documents.appendingPathComponent("Saves", isDirectory: true) }
    var statesFolder: URL { root.appendingPathComponent("States", isDirectory: true) }
    var artworkFolder: URL { root.appendingPathComponent("Artwork", isDirectory: true) }
    private var indexURL: URL { root.appendingPathComponent("library.json") }

    init(root: URL? = nil, documents: URL? = nil) {
        let fm = FileManager.default
        self.root = root ?? fm.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        self.documents = documents ?? fm.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for folder in [self.root, romsFolder, savesFolder, statesFolder, artworkFolder] {
            try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        }
        load()
        migrateFromPrivateStorage()
        scanForNewGames()
        fetchMissingArtwork()
    }

    // MARK: Paths

    func romURL(for game: Game) -> URL { romsFolder.appendingPathComponent(game.romFileName) }
    /// Battery save named after the game file, which is what most emulators expect.
    func saveURL(for game: Game) -> URL {
        let base = (game.romFileName as NSString).deletingPathExtension
        return savesFolder.appendingPathComponent(base + ".sav")
    }
    func statesFolder(for game: Game) -> URL {
        let url = statesFolder.appendingPathComponent(game.id.uuidString, isDirectory: true)
        try? FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        return url
    }

    // MARK: Import

    /// Copies files picked in the Files app into the library.
    /// Returns messages for files that couldn't be imported.
    @discardableResult
    func importFiles(_ urls: [URL]) -> [String] {
        var problems: [String] = []
        for url in urls {
            do {
                try importFile(url)
            } catch {
                problems.append(error.localizedDescription)
            }
        }
        save()
        fetchMissingArtwork()
        return problems
    }

    private func importFile(_ url: URL) throws {
        let accessing = url.startAccessingSecurityScopedResource()
        defer { if accessing { url.stopAccessingSecurityScopedResource() } }

        let name = url.lastPathComponent
        // A game tapped inside our own ROMs folder in the Files app is already
        // in the library; just make sure the list knows about it.
        if url.deletingLastPathComponent().standardizedFileURL.path == romsFolder.standardizedFileURL.path {
            scanForNewGames()
            return
        }
        guard let extensionPlatform = GamePlatform(fileExtension: url.pathExtension) else {
            throw ImportError.unsupportedFile(name)
        }

        let id = UUID()
        let title = url.deletingPathExtension().lastPathComponent
        let fileName = uniqueFileName(base: title, ext: url.pathExtension.lowercased())
        let destination = romsFolder.appendingPathComponent(fileName)
        try FileManager.default.copyItem(at: url, to: destination)

        // Ask the core whether it can actually run this file.
        guard emu_detect_platform(destination.path) != EmuPlatformUnknown else {
            try? FileManager.default.removeItem(at: destination)
            throw ImportError.notAGame(name)
        }
        let platform = GamePlatform.detect(romURL: destination) ?? extensionPlatform

        games.append(Game(id: id, title: title, platform: platform,
                          romFileName: fileName, dateAdded: Date(), lastPlayed: nil))
    }

    // MARK: Editing

    func markPlayed(_ game: Game) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].lastPlayed = Date()
        save()
    }

    func rename(_ game: Game, to title: String) {
        guard let index = games.firstIndex(where: { $0.id == game.id }) else { return }
        games[index].title = title
        save()
    }

    func delete(_ game: Game) {
        let fm = FileManager.default
        try? fm.removeItem(at: romURL(for: game))
        // The battery save stays in Saves/ so progress isn't lost by accident.
        try? fm.removeItem(at: statesFolder.appendingPathComponent(game.id.uuidString))
        try? fm.removeItem(at: artworkURL(for: game))
        games.removeAll { $0.id == game.id }
        save()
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

    // MARK: Files app folders

    /// A file name in ROMs/ that doesn't clash with an existing game.
    private func uniqueFileName(base: String, ext: String) -> String {
        let fm = FileManager.default
        let cleaned = base.replacingOccurrences(of: "/", with: "-").replacingOccurrences(of: ":", with: "-")
        var candidate = "\(cleaned).\(ext)"
        var n = 2
        while fm.fileExists(atPath: romsFolder.appendingPathComponent(candidate).path) {
            candidate = "\(cleaned) (\(n)).\(ext)"
            n += 1
        }
        return candidate
    }

    /// Syncs the list with ROMs/: adds games dropped in through the Files app
    /// and drops entries whose file was deleted there.
    func scanForNewGames() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(atPath: romsFolder.path) else { return }
        let present = Set(files)
        let before = games.count
        games.removeAll { !present.contains($0.romFileName) }
        var changed = games.count != before
        let known = Set(games.map(\.romFileName))
        for name in files.sorted() where !known.contains(name) {
            let url = romsFolder.appendingPathComponent(name)
            guard GamePlatform(fileExtension: url.pathExtension) != nil,
                  let platform = GamePlatform.detect(romURL: url) else { continue }
            games.append(Game(id: UUID(), title: url.deletingPathExtension().lastPathComponent,
                              platform: platform, romFileName: name, dateAdded: Date(), lastPlayed: nil))
            changed = true
        }
        if changed {
            save()
            fetchMissingArtwork()
        }
    }

    /// Earlier builds kept games and saves in private storage under UUID names.
    /// Move them into the Files app folders with readable names.
    private func migrateFromPrivateStorage() {
        let fm = FileManager.default
        let oldROMs = root.appendingPathComponent("ROMs", isDirectory: true)
        let oldSaves = root.appendingPathComponent("Saves", isDirectory: true)
        guard fm.fileExists(atPath: oldROMs.path) else { return }
        for index in games.indices {
            let game = games[index]
            let oldROM = oldROMs.appendingPathComponent(game.romFileName)
            guard fm.fileExists(atPath: oldROM.path) else { continue }
            let ext = (game.romFileName as NSString).pathExtension
            let newName = uniqueFileName(base: game.title, ext: ext)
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

    // MARK: Persistence

    private func load() {
        guard let data = try? Data(contentsOf: indexURL),
              let decoded = try? JSONDecoder().decode([Game].self, from: data) else { return }
        games = decoded
    }

    private func save() {
        guard let data = try? JSONEncoder().encode(games) else { return }
        try? data.write(to: indexURL, options: .atomic)
    }
}
