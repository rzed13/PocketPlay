// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Compression
import EmuCore
import XCTest
@testable import PocketPlay

/// ROM patches, archives and folders, library pages, favorites and per-game settings.
@MainActor
final class LibraryFeaturesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibraryFeatures-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Patch files, made here

    private func number(_ value: Int) -> [UInt8] {
        var v = value, out: [UInt8] = []
        while true {
            let x = UInt8(v & 0x7F)
            v >>= 7
            if v == 0 { out.append(0x80 | x); return out }
            out.append(x)
            v -= 1
        }
    }

    private func le32(_ v: UInt32) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF), UInt8(v >> 16 & 0xFF), UInt8(v >> 24)] }

    private func footer(_ body: [UInt8], source: [UInt8], target: [UInt8]) -> Data {
        var out = body + le32(CRC32.checksum(source)) + le32(CRC32.checksum(target))
        out += le32(CRC32.checksum(out))
        return Data(out)
    }

    /// A BPS patch: the unchanged start read from the game, the rest written out, and
    /// a run copied from what was already written.
    private func bps(from source: [UInt8], to target: [UInt8]) -> Data {
        var same = 0
        while same < min(source.count, target.count), source[same] == target[same] { same += 1 }
        var body = Array("BPS1".utf8) + number(source.count) + number(target.count) + number(0)
        if same > 0 { body += number(((same - 1) << 2) | 0) }
        if same < target.count {
            body += number(((target.count - same - 1) << 2) | 1) + target[same...]
        }
        return footer(body, source: source, target: target)
    }

    /// A UPS patch: each run of changed bytes as one hunk.
    private func ups(from source: [UInt8], to target: [UInt8]) -> Data {
        var body = Array("UPS1".utf8) + number(source.count) + number(target.count)
        var at = 0, last = 0
        while at < target.count {
            let s = at < source.count ? source[at] : 0
            guard s != target[at] else { at += 1; continue }
            body += number(at - last)
            while at < target.count, (at < source.count ? source[at] : 0) != target[at] {
                body.append((at < source.count ? source[at] : 0) ^ target[at])
                at += 1
            }
            body.append(0)
            at += 1
            last = at
        }
        return footer(body, source: source, target: target)
    }

    private let game = [UInt8]((0..<4096).map { UInt8($0 & 0xFF) })

    func testIPSWritesRunsGrowsAndCuts() throws {
        var patch = Array("PATCH".utf8)
        patch += [0x00, 0x00, 0x10, 0x00, 0x03, 0xAA, 0xBB, 0xCC]          // 3 bytes at 0x10
        patch += [0x00, 0x00, 0x20, 0x00, 0x00, 0x00, 0x04, 0x77]          // 4 x 0x77 at 0x20 (a run)
        patch += [0x00, 0x10, 0x00, 0x00, 0x02, 0x01, 0x02]                // past the end: grows it
        patch += Array("EOF".utf8)
        let out = [UInt8](try ROMPatcher.apply(Data(patch), to: Data(game)))
        XCTAssertEqual(Array(out[0x10..<0x13]), [0xAA, 0xBB, 0xCC])
        XCTAssertEqual(Array(out[0x20..<0x24]), [0x77, 0x77, 0x77, 0x77])
        XCTAssertEqual(out.count, 0x1002)
        XCTAssertEqual(out[0x30], game[0x30])

        let cut = Array("PATCH".utf8) + Array("EOF".utf8) + [0x00, 0x08, 0x00]
        XCTAssertEqual(try ROMPatcher.apply(Data(cut), to: Data(game)).count, 0x800)
        XCTAssertThrowsError(try ROMPatcher.apply(Data(Array("PATCH".utf8) + [0, 0, 1, 0, 5, 1]), to: Data(game)))
    }

    func testBPSAndUPSApplyAndCheckTheGame() throws {
        var target = game
        target.replaceSubrange(1000..<1010, with: [UInt8](repeating: 0xEE, count: 10))
        target += [1, 2, 3, 4]
        XCTAssertEqual([UInt8](try ROMPatcher.apply(bps(from: game, to: target), to: Data(game))), target)
        XCTAssertEqual([UInt8](try ROMPatcher.apply(ups(from: game, to: target), to: Data(game))), target)

        // For a different version of the game: refused.
        var other = game
        other[5] ^= 1
        XCTAssertThrowsError(try ROMPatcher.apply(bps(from: game, to: target), to: Data(other))) {
            XCTAssertEqual($0 as? ROMPatcher.PatchError, .wrongGame)
        }
        XCTAssertThrowsError(try ROMPatcher.apply(ups(from: game, to: target), to: Data(other))) {
            XCTAssertEqual($0 as? ROMPatcher.PatchError, .wrongGame)
        }
        // A damaged patch (its own checksum fails).
        var broken = [UInt8](bps(from: game, to: target))
        broken[8] ^= 0xFF
        XCTAssertThrowsError(try ROMPatcher.apply(Data(broken), to: Data(game))) {
            XCTAssertEqual($0 as? ROMPatcher.PatchError, .damaged)
        }
        XCTAssertThrowsError(try ROMPatcher.apply(Data("hello".utf8), to: Data(game))) {
            XCTAssertEqual($0 as? ROMPatcher.PatchError, .unknownFormat)
        }
    }

    // MARK: Patches on a game

    private func makeLibrary(_ name: String = "Device") -> GameLibrary {
        let device = folder.appendingPathComponent(name)
        return GameLibrary(root: device.appendingPathComponent("Library"), documents: device.appendingPathComponent("Documents"),
                           deletions: PendingDeletions(url: device.appendingPathComponent("deletions.json")),
                           looksUpArtwork: false, migrateNow: true)
    }

    private func addGame(_ library: GameLibrary, title: String = "QUEST") throws -> Game {
        let url = folder.appendingPathComponent("\(title).gb")
        try TestDevice.rom(title: title).write(to: url)
        return try library.importGame(url, move: false)
    }

    func testPatchedGameStartsPatchedAndTheGameFileIsUntouched() throws {
        let library = makeLibrary()
        let game = try addGame(library)
        let original = [UInt8](try Data(contentsOf: library.romURL(for: game)))
        var target = original
        target[0x200] = 0x42
        let patchFile = folder.appendingPathComponent("Fix.bps")
        try bps(from: original, to: target).write(to: patchFile)
        let patch = try library.addPatch(patchFile, to: game)
        XCTAssertEqual(patch.name, "Fix")

        var files = try library.launchFiles(for: game)
        XCTAssertNotEqual(files.rom, library.romURL(for: game))
        XCTAssertEqual([UInt8](try Data(contentsOf: files.rom)), target)
        XCTAssertEqual([UInt8](try Data(contentsOf: library.romURL(for: game))), original)
        XCTAssertEqual(files.save, library.saveURL(for: game), "the same save by default")

        library.updateExtras(of: game) { $0.patches[0].separateSave = true }
        files = try library.launchFiles(for: game)
        XCTAssertEqual(files.save.lastPathComponent, "\(patch.id.uuidString).sav")

        library.updateExtras(of: game) { $0.patches[0].enabled = false }
        files = try library.launchFiles(for: game)
        XCTAssertEqual(files.rom, library.romURL(for: game))

        // A patch for another game isn't added.
        let wrong = folder.appendingPathComponent("Wrong.ups")
        try ups(from: [UInt8](repeating: 1, count: 100), to: [UInt8](repeating: 2, count: 100)).write(to: wrong)
        XCTAssertThrowsError(try library.addPatch(wrong, to: game))
        XCTAssertEqual(library.extras(for: game).patches.count, 1)

        // A second patch, then the order changed: they're applied in the new order.
        var second = original
        second[0x200] = 0x99
        second[0x300] = 0x55
        let secondFile = folder.appendingPathComponent("Two.bps")
        try bps(from: original, to: second).write(to: secondFile)
        library.updateExtras(of: game) { $0.patches[0].enabled = true; $0.patches[0].separateSave = false }
        let two = try library.addPatch(secondFile, to: game)
        library.movePatches(of: game, from: [1], to: 0)
        XCTAssertEqual(library.extras(for: game).patches.map(\.id), [two.id, patch.id])
        library.removePatch(two, from: game)
        library.removePatch(patch, from: game)
        XCTAssertTrue(library.extras(for: game).patches.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.patchURL(patch, of: game).path))
    }

    // MARK: Favorites, settings and pages

    func testFavoritesAndSettingsAreKeptAndAPlainGameHasNoFile() throws {
        let library = makeLibrary()
        let game = try addGame(library)
        let file = GameExtras.url(in: library.extrasFolder(for: game))
        XCTAssertFalse(library.isFavorite(game))
        library.setFavorite(game, true)
        XCTAssertTrue(library.isFavorite(game))
        XCTAssertEqual(library.favoriteIDs, [game.id])
        library.updateExtras(of: game) { $0.settings.speed = 2; $0.settings.screenEffect = .lcdGrid }
        XCTAssertEqual(GameExtras.load(from: library.extrasFolder(for: game)).settings.speed, 2)

        // Deleting all save states leaves them.
        library.deleteStates(of: game)
        XCTAssertTrue(library.isFavorite(game))

        library.setFavorite(game, false)
        library.updateExtras(of: game) { $0.settings = GameSettings() }
        XCTAssertFalse(library.isFavorite(game))
        // Cleared, not deleted: sync sends it as the newest version.
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
        XCTAssertEqual(GameExtras.load(from: library.extrasFolder(for: game)), GameExtras())

        let plain = try addGame(library, title: "PLAIN")
        library.updateExtras(of: plain) { $0.settings = GameSettings() }
        XCTAssertFalse(FileManager.default.fileExists(atPath: GameExtras.url(in: library.extrasFolder(for: plain)).path),
                       "nothing ever set, nothing to sync")
    }

    func testScreenEffectOfTheGameOnScreen() {
        defer { DisplayOptions.gameOverride = nil }
        DisplayOptions.gameOverride = (GameScreenEffect.scanlines.options, .snes)
        XCTAssertTrue(DisplayOptions.current(for: .snes).scanlines)
        XCTAssertEqual(DisplayOptions.current(for: .gba), DisplayOptions.current(for: .gba, defaults: UserDefaults()))
        DisplayOptions.gameOverride = (GameScreenEffect.lcdGrid.options, .gb)
        XCTAssertTrue(DisplayOptions.current(for: .gbc).lcdGrid, "a GB game run as GBC")
        DisplayOptions.gameOverride = nil
        XCTAssertFalse(DisplayOptions.current(for: .snes, defaults: UserDefaults()).scanlines)
    }

    private func game(_ title: String, _ platform: GamePlatform, added: TimeInterval, played: TimeInterval? = nil) -> Game {
        Game(id: UUID(), title: title, platform: platform, romFileName: "\(title).x",
             dateAdded: Date(timeIntervalSince1970: added), lastPlayed: played.map(Date.init(timeIntervalSince1970:)), sha1: nil)
    }

    func testPagesSearchAndSort() {
        let zelda = game("Zeta Quest", .gba, added: 1, played: 50)
        let alpha = game("Alpha Run", .gb, added: 3)
        let mid = game("Mid Kart", .snes, added: 2, played: 10)
        let all = [zelda, alpha, mid]

        XCTAssertEqual(LibraryPage.pages(for: all), [.recent, .console(.gb), .console(.gba), .console(.snes)])
        XCTAssertEqual(LibraryPage.pages(for: all, favorites: [mid.id]),
                       [.recent, .favorites, .console(.gb), .console(.gba), .console(.snes)])
        XCTAssertEqual(LibraryPage.pages(for: all, favorites: [mid.id], showRecent: false, showFavorites: false),
                       [.console(.gb), .console(.gba), .console(.snes)])
        XCTAssertEqual(LibraryPage.pages(for: [], showRecent: false), [.recent], "never no pages")
        XCTAssertEqual(LibraryPage.resolve("favorites", pages: [.recent, .console(.gb)]), .recent)
        XCTAssertEqual(LibraryPage(rawValue: "favorites"), .favorites)

        XCTAssertEqual(LibraryPage.recent.games(from: all).map(\.title), ["Zeta Quest", "Mid Kart", "Alpha Run"])
        XCTAssertEqual(LibraryPage.recent.games(from: all, sort: .title).map(\.title), ["Alpha Run", "Mid Kart", "Zeta Quest"])
        XCTAssertEqual(LibraryPage.recent.games(from: all, sort: .dateAdded).map(\.title), ["Alpha Run", "Mid Kart", "Zeta Quest"])
        XCTAssertEqual(LibraryPage.recent.games(from: all, sort: .console).map(\.title), ["Alpha Run", "Zeta Quest", "Mid Kart"])
        XCTAssertEqual(LibraryPage.recent.games(from: all, search: "kart").map(\.title), ["Mid Kart"])
        XCTAssertEqual(LibraryPage.favorites.games(from: all, favorites: [alpha.id, zelda.id]).map(\.title), ["Zeta Quest", "Alpha Run"])
        XCTAssertEqual(LibraryPage.console(.gb).games(from: all, search: "zeta"), [])

        XCTAssertEqual(LibraryPage.recent.title, "All")
        XCTAssertEqual(LibraryPage.recent.games(from: all, sort: .title, reversed: true).map(\.title), ["Zeta Quest", "Mid Kart", "Alpha Run"])
        let defaults = UserDefaults(suiteName: "LibrarySort-\(UUID().uuidString)")!
        // Choosing a sort again turns it around; a different one starts the usual way.
        LibraryPage.recent.choose(.title, defaults)
        XCTAssertEqual(LibraryPage.recent.sort(defaults), .title)
        XCTAssertFalse(LibraryPage.recent.isReversed(defaults))
        LibraryPage.recent.choose(.title, defaults)
        XCTAssertTrue(LibraryPage.recent.isReversed(defaults))
        LibraryPage.recent.choose(.console, defaults)
        XCTAssertFalse(LibraryPage.recent.isReversed(defaults))
        defaults.removeObject(forKey: LibraryPage.recent.sortKey)
        XCTAssertEqual(LibraryPage.console(.gb).sort(defaults), .recentlyPlayed)
        defaults.set(LibrarySort.title.rawValue, forKey: LibraryPage.console(.gb).sortKey)
        XCTAssertEqual(LibraryPage.console(.gb).sort(defaults), .title)
        XCTAssertEqual(LibraryPage.recent.sort(defaults), .recentlyPlayed, "each page has its own")
    }

    // MARK: Importing folders and archives

    private func deflate(_ data: Data) -> Data {
        let out = UnsafeMutablePointer<UInt8>.allocate(capacity: data.count + 1024)
        defer { out.deallocate() }
        let n = data.withUnsafeBytes {
            compression_encode_buffer(out, data.count + 1024, $0.bindMemory(to: UInt8.self).baseAddress!, data.count, nil, COMPRESSION_ZLIB)
        }
        return Data(bytes: out, count: n)
    }

    /// A zip with one file stored and the others deflated.
    private func zip(_ files: [(name: String, data: Data)]) -> Data {
        func le16(_ v: Int) -> [UInt8] { [UInt8(v & 0xFF), UInt8(v >> 8 & 0xFF)] }
        var out: [UInt8] = [], directory: [UInt8] = []
        for (index, file) in files.enumerated() {
            let stored = index == 0
            let body = stored ? file.data : deflate(file.data)
            let name = Array(file.name.utf8)
            let crc = le32(CRC32.checksum(file.data))
            let common = le16(20) + le16(0) + le16(stored ? 0 : 8) + le16(0) + le16(0) + crc
                + le32(UInt32(body.count)) + le32(UInt32(file.data.count)) + le16(name.count) + le16(0)
            directory += le32(0x0201_4B50) + le16(20) + common + le16(0) + le16(0) + le16(0) + le32(0) + le32(UInt32(out.count)) + name
            out += le32(0x0403_4B50) + common + name + [UInt8](body)
        }
        let end = le32(0x0605_4B50) + le16(0) + le16(0) + le16(files.count) + le16(files.count)
            + le32(UInt32(directory.count)) + le32(UInt32(out.count)) + le16(0)
        return Data(out + directory + end)
    }

    func testZipFilesAreRead() throws {
        let one = TestDevice.rom(title: "ONE"), two = Data((0..<100_000).map { UInt8($0 % 7) })
        let url = folder.appendingPathComponent("pack.zip")
        try zip([("One.gb", one), ("Folder/Two.bin", two)]).write(to: url)
        let archive = try ZipArchive(url: url)
        XCTAssertEqual(archive.entries.map(\.name), ["One.gb", "Folder/Two.bin"])
        let a = folder.appendingPathComponent("a"), b = folder.appendingPathComponent("b")
        try archive.extract(archive.entries[0], to: a)
        try archive.extract(archive.entries[1], to: b)
        XCTAssertEqual(try Data(contentsOf: a), one)
        XCTAssertEqual(try Data(contentsOf: b), two)
        XCTAssertThrowsError(try ZipArchive(url: a), "not a zip")
    }

    /// Made with libarchive (bsdtar --format 7zip, LZMA2): Sub/Seven Test.gb and readme.txt.
    private let sevenZip = Data(base64Encoded: "N3q8ryccAAN6dl3V9wAAAAAAAAAcAAAAAAAAANlFxYrggAkAZl0AAG/bA7TzurzwXXgjjinM11hNGVKO73JnN0WzEoS7FGGruZeLU9A4HlaAXNSbky3S4gXdzsMnqhNvWwkYsklHwjd7aMQGj/wFRzBE6c3rnY0epzkljAbEnCtLRmytBboFn5jMiuwAAOAAsQCBXQAAgTMHrg/URIl9QMCQ0v90ofhyo8e91G4nreb5YPmPtRe0rZUIHx9Vdl6S9/oD2j1oV2zLkTQQOv70sAe/ezzeFoGoeuO8b8EzHViOqWxsIsmZDC5K/vbh8SOVpW42KicxLLL6oKHVMCH1hGTvA0KLZ7MndCtKshLBeqV7agAAAAAAFwZuAQmAiQAHCwEAASEhARYMgLIKAZBPzSQAAA==")!

    func testImportsFoldersZipsAnd7zWithASummary() throws {
        let library = makeLibrary()
        let picked = folder.appendingPathComponent("Picked", isDirectory: true)
        let inner = picked.appendingPathComponent("More", isDirectory: true)
        try FileManager.default.createDirectory(at: inner, withIntermediateDirectories: true)
        try TestDevice.rom(title: "LOOSE").write(to: picked.appendingPathComponent("Loose.gb"))
        try TestDevice.rom(title: "DEEP").write(to: inner.appendingPathComponent("Deep.gbc"))
        try Data("notes".utf8).write(to: picked.appendingPathComponent("notes.txt"))
        try zip([("Zipped.gb", TestDevice.rom(title: "ZIPPED")), ("Copy.gb", TestDevice.rom(title: "LOOSE"))])
            .write(to: inner.appendingPathComponent("games.zip"))
        try sevenZip.write(to: picked.appendingPathComponent("seven.7z"))

        let summary = library.importItems([picked])
        XCTAssertEqual(Set(summary.imported), ["Loose", "Deep", "Zipped", "Seven Test"])
        XCTAssertEqual(summary.duplicates, ["Loose"], "the zip's copy of Loose is the same game")
        XCTAssertEqual(summary.skipped.count, 1)
        XCTAssertTrue(summary.skipped[0].contains("notes.txt"))
        XCTAssertEqual(library.games.count, 4)
        XCTAssertEqual(summary.title, "4 Games Imported")

        let again = library.importItems([picked])
        XCTAssertTrue(again.imported.isEmpty)
        XCTAssertEqual(again.title, "No New Games")
        // Nothing extracted is left behind.
        let leftovers = (try? FileManager.default.contentsOfDirectory(atPath: library.incomingFolder.path)) ?? []
        XCTAssertTrue(leftovers.isEmpty, "\(leftovers)")
    }

    // MARK: Importing from Delta

    func testDeltaSyncNamesAreRecognised() {
        let hash = "0123456789abcdef0123456789abcdef01234567"
        XCTAssertEqual(DeltaSave.gameHash(inName: "GameSave-\(hash.uppercased())"), hash)
        XCTAssertEqual(DeltaSave.gameHash(inName: "GameSave-\(hash).sav"), hash)
        XCTAssertEqual(DeltaSave.gameHash(inName: "\(hash).dsv"), hash, "a DS export named by its id")
        XCTAssertTrue(DeltaSave.isSaveFile("\(hash).dsv"))
        XCTAssertFalse(DeltaSave.isSaveFile(hash), "a bare hash with no extension is not claimed")
        XCTAssertNil(DeltaSave.gameHash(inName: "GameSave-1234"))
        XCTAssertNil(DeltaSave.gameHash(inName: "Game-\(hash)"))
        XCTAssertTrue(DeltaSave.isSaveFile("Pokemon.srm"))
        XCTAssertTrue(DeltaSave.isSaveFile("GameSave-\(hash)"))
        XCTAssertFalse(DeltaSave.isSaveFile("notes.txt"))
    }

    func testDeltaSavesGoToTheirGamesAndNeverReplaceWithoutAsking() throws {
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let sha1 = try XCTUnwrap(game.sha1)
        let picked = folder.appendingPathComponent("Delta", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        let first = Data(repeating: 0x11, count: 8192)
        try first.write(to: picked.appendingPathComponent("GameSave-\(sha1.uppercased())"))
        try Data(repeating: 0x22, count: 8192).write(to: picked.appendingPathComponent("GameSave-" + String(repeating: "a", count: 40)))
        try Data().write(to: picked.appendingPathComponent("Empty.sav"))

        // By fingerprint: the save is added; one for a game that isn't here waits to be assigned.
        var summary = library.importItems([picked])
        XCTAssertEqual(summary.savesAdded, ["QUEST"])
        XCTAssertEqual(summary.savesUnmatched.count, 1)
        XCTAssertEqual(summary.skipped.count, 1, "the empty save")
        XCTAssertEqual(summary.title, "1 Save Imported")
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), first)
        XCTAssertEqual(library.unmatchedSaves.count, 1)

        // The same again changes nothing.
        summary = library.importItems([picked.appendingPathComponent("GameSave-\(sha1.uppercased())")])
        XCTAssertEqual(summary.savesUnchanged, ["QUEST"])
        XCTAssertEqual(summary.title, "Saves Already Up to Date")

        // A different save for a game that has one is kept aside, and the game's save stays.
        let other = Data(repeating: 0x33, count: 8192)
        let second = folder.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: second, withIntermediateDirectories: true)
        try other.write(to: second.appendingPathComponent("QUEST.sav"))
        summary = library.importItems([second])
        XCTAssertEqual(summary.savesToChoose, ["QUEST"])
        XCTAssertTrue(summary.needsAnswer)
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), first)
        XCTAssertEqual(library.pendingSaveImports.count, 1)

        // Keeping the current one backs the unused imported one up, and clears the question.
        let keeper = library.pendingSaveImports[0]
        XCTAssertTrue(library.resolveImport(keeper, useImported: false))
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), first)
        XCTAssertTrue(library.pendingSaveImports.isEmpty)
        let kept = (try? FileManager.default.subpathsOfDirectory(atPath: library.backupsFolder.path)) ?? []
        XCTAssertTrue(kept.contains { $0.hasSuffix("Not used - QUEST.sav") }, "\(kept)")
        summary = library.importItems([second])
        XCTAssertEqual(summary.savesToChoose, ["QUEST"])

        // Choosing the imported one backs the old one up.
        XCTAssertTrue(library.resolveImport(library.pendingSaveImports[0], useImported: true))
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), other)
        let backups = (try? FileManager.default.subpathsOfDirectory(atPath: library.backupsFolder.path)) ?? []
        XCTAssertTrue(backups.contains { $0.hasSuffix("Replaced - QUEST.sav") }, "\(backups)")
    }

    func testDesmumeDsvFooterIsStripped() throws {
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let raw = Data((0..<8192).map { UInt8($0 % 251) })
        let footer = Data("|<--Snip above here to create a raw sav by excluding this DeSmuME savedata footer:".utf8)
            + Data(repeating: 0, count: 24) + Data("|-DESMUME SAVE-|".utf8)
        XCTAssertEqual(footer.count, 122)
        XCTAssertEqual(DeltaSave.rawSave(from: raw + footer), raw)
        XCTAssertEqual(DeltaSave.rawSave(from: raw), raw, "no footer: unchanged")
        let url = folder.appendingPathComponent("QUEST.dsv")
        try (raw + footer).write(to: url)
        let summary = library.importItems([url])
        XCTAssertEqual(summary.savesAdded, ["QUEST"])
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), raw)
        // Opened from another app (the library's own open-in path) takes the same route.
        let again = folder.appendingPathComponent("Other/QUEST.dsv")
        try FileManager.default.createDirectory(at: again.deletingLastPathComponent(), withIntermediateDirectories: true)
        try (raw + footer).write(to: again)
        XCTAssertTrue(library.importFiles([again]).isEmpty)
    }

    func testDeltaListShowsGamesPicksTheNewestAndImportsTheTicked() async throws {
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let sha1 = try XCTUnwrap(game.sha1)
        let picked = folder.appendingPathComponent("Sync", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        let old = picked.appendingPathComponent("GameSave-\(sha1)"), new = picked.appendingPathComponent("QUEST.sav")
        try Data(repeating: 1, count: 2048).write(to: old)
        try Data(repeating: 2, count: 2048).write(to: new)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -86_400)], ofItemAtPath: old.path)
        let stranger = picked.appendingPathComponent("GameSave-" + String(repeating: "b", count: 40))
        try Data(repeating: 3, count: 2048).write(to: stranger)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: -172_800)], ofItemAtPath: stranger.path)
        try Data("state".utf8).write(to: picked.appendingPathComponent("Quest.svs"))
        // A copy left by 0.10.3 for the unmatched save, which would otherwise be asked about again.
        try FileManager.default.createDirectory(at: library.savesFolder, withIntermediateDirectories: true)
        let leftover = library.savesFolder.appendingPathComponent("Delta Save bbbbbbbb.sav")
        try Data(repeating: 2, count: 2048).write(to: leftover)
        let model = DeltaImportModel()
        model.scan([picked], library: library)
        for _ in 0..<100 where model.scanning || model.candidates.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(model.candidates.count, 3)
        XCTAssertTrue(model.skipped.contains { $0.contains("save state") })
        XCTAssertEqual(model.readyCount, 1, "two saves for one game: the newer; the unknown hash waits for a game")
        let unknown = try XCTUnwrap(model.candidates.first { $0.gameID == nil })
        XCTAssertFalse(unknown.selected)
        model.setGame(sha1, for: unknown.id)
        XCTAssertEqual(model.readyCount, 1, "still one save for the game: the newest")
        model.importSelected(into: library)
        XCTAssertEqual(model.result?.savesAdded, ["QUEST"])
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), Data(repeating: 2, count: 2048))
        XCTAssertTrue(model.candidates.isEmpty)
        XCTAssertEqual(model.result?.title, "1 Save Imported", "the result stays for the page to show")
        XCTAssertFalse(FileManager.default.fileExists(atPath: leftover.path), "the same save, left over, is cleaned up")
    }

    func testNothingFoundIsSaidRatherThanShownAsAnEmptyPage() async throws {
        let library = makeLibrary()
        let picked = folder.appendingPathComponent("Nothing", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        try Data("x".utf8).write(to: picked.appendingPathComponent("notes.txt"))
        let model = DeltaImportModel()
        model.scan([picked], library: library)
        for _ in 0..<100 where model.scanning || model.result == nil { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertTrue(model.candidates.isEmpty)
        XCTAssertEqual(model.result?.skipped.count, 1)
    }

    func testImportingASaveClearsAllStatesIntoSyncBackups() throws {
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let states = library.statesFolder(for: game)
        try FileManager.default.createDirectory(at: states, withIntermediateDirectories: true)
        try Data("old memory".utf8).write(to: states.appendingPathComponent("slot-0.ss"))
        try Data("mine".utf8).write(to: states.appendingPathComponent("slot-3.ss"))
        let url = folder.appendingPathComponent("QUEST.sav")
        try Data(repeating: 9, count: 2048).write(to: url)
        let summary = library.importItems([url])
        XCTAssertEqual(summary.savesAdded, ["QUEST"])
        XCTAssertEqual(summary.statesCleared, ["QUEST (2)"])
        XCTAssertTrue(summary.message.contains("Save states and resume point cleared"))
        XCTAssertTrue(library.stateSlots(game).isEmpty, "no resume point or states: a cold start loads the save")
        let backups = (try? FileManager.default.subpathsOfDirectory(atPath: library.backupsFolder.path)) ?? []
        XCTAssertTrue(backups.contains { $0.hasSuffix("Save States/slot-0.ss") }, "\(backups)")
        XCTAssertTrue(backups.contains { $0.hasSuffix("Save States/slot-3.ss") }, "your own states are kept, not erased")
        XCTAssertTrue(library.deletions.all.keys.contains { $0.kind == .state && $0.slot == 0 }, "sync won't bring it back")
        XCTAssertTrue(library.deletions.all.keys.contains { $0.kind == .state && $0.slot == 3 })

        // Choosing the imported save over an existing one does the same.
        try Data("newer memory".utf8).write(to: states.appendingPathComponent("slot-0.ss"))
        let other = folder.appendingPathComponent("Other", isDirectory: true)
        try FileManager.default.createDirectory(at: other, withIntermediateDirectories: true)
        try Data(repeating: 8, count: 2048).write(to: other.appendingPathComponent("QUEST.sav"))
        XCTAssertEqual(library.importItems([other]).savesToChoose, ["QUEST"])
        try Data("mine again".utf8).write(to: states.appendingPathComponent("slot-5.ss"))
        XCTAssertEqual(library.stateSlots(game).count, 2, "nothing changes until the player chooses")
        XCTAssertTrue(library.resolveImport(library.pendingSaveImports[0], useImported: true))
        XCTAssertTrue(library.stateSlots(game).isEmpty, "choosing the imported save clears the states too")
    }

    func testAnUnknownDeltaIdIsRememberedOnceTheGameIsPicked() async throws {
        let defaults = UserDefaults.standard
        let hash = "ce81046eda7d232513069519cb2085349896dec7"
        defaults.removeObject(forKey: "deltaImport.knownGames")
        defer { defaults.removeObject(forKey: "deltaImport.knownGames") }
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let sha1 = try XCTUnwrap(game.sha1)
        let picked = folder.appendingPathComponent("Exports", isDirectory: true)
        try FileManager.default.createDirectory(at: picked, withIntermediateDirectories: true)
        let url = picked.appendingPathComponent("\(hash).dsv")
        try Data(repeating: 5, count: 524_288).write(to: url)
        let model = DeltaImportModel()
        model.scan([picked], library: library)
        for _ in 0..<100 where model.scanning || model.candidates.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        let candidate = try XCTUnwrap(model.candidates.first)
        XCTAssertNil(candidate.gameID, "Delta's id isn't a game's SHA-1 here")
        XCTAssertTrue(candidate.isHashName)
        XCTAssertEqual(DeltaSave.platforms(forSize: candidate.size), [.nds])
        model.setGame(sha1, for: candidate.id)
        model.importSelected(into: library)
        XCTAssertEqual(model.result?.savesAdded, ["QUEST"])
        // Next time the same id is that game, without asking.
        let again = DeltaImportModel()
        again.scan([picked], library: library)
        for _ in 0..<100 where again.scanning || again.candidates.isEmpty { try await Task.sleep(nanoseconds: 50_000_000) }
        XCTAssertEqual(again.candidates.first?.gameID, sha1)
    }

    func testSavesInAZipAndSrmFilesAreFound() throws {
        let library = makeLibrary()
        let game = try addGame(library, title: "QUEST")
        let save = Data(repeating: 0x44, count: 4096)
        let url = folder.appendingPathComponent("export.zip")
        try zip([("Delta/QUEST.srm", save), ("readme.txt", Data("hi".utf8))]).write(to: url)
        let summary = library.importItems([url])
        XCTAssertEqual(summary.savesAdded, ["QUEST"])
        XCTAssertEqual(try Data(contentsOf: library.saveURL(for: game)), save)
    }
}

/// Favorites, settings and patches sync between devices.
@MainActor
final class LibraryFeaturesSyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("LibrarySync-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testFavoritesSettingsAndPatchesSync() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        phone.library.setFavorite(mine, true)
        phone.library.updateExtras(of: mine) { $0.settings.speed = 2 }
        let ips = Data(Array("PATCH".utf8) + [0, 0x02, 0x00, 0, 1, 0x42] + Array("EOF".utf8))
        let patchFile = folder.appendingPathComponent("Hack.ips")
        try ips.write(to: patchFile)
        let patch = try phone.library.addPatch(patchFile, to: mine)

        try await phone.sync(cloud)
        XCTAssertNotNil(cloud.record(.extras(mine.sha1!)))
        try await tablet.sync(cloud)
        XCTAssertTrue(tablet.library.isFavorite(theirs))
        XCTAssertEqual(tablet.library.extras(for: theirs).settings.speed, 2)
        XCTAssertEqual(try Data(contentsOf: tablet.library.patchURL(patch, of: theirs)), ips)
        XCTAssertEqual([UInt8](try Data(contentsOf: try tablet.library.launchFiles(for: theirs).rom))[0x200], 0x42)

        // Unstarred and the patch removed on the tablet: the phone follows.
        tablet.library.setFavorite(theirs, false)
        tablet.library.removePatch(patch, from: theirs)
        try await tablet.sync(cloud)
        try await phone.sync(cloud)
        XCTAssertFalse(phone.library.isFavorite(mine))
        XCTAssertTrue(phone.library.extras(for: mine).patches.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.library.patchURL(patch, of: mine).path))
    }

    /// A game that is only a favorite (nothing else set), unstarred: it stays unstarred
    /// through syncs on this device, and the other device follows.
    func testUnfavoritingAFavoriteOnlyGameSticksThroughSync() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        phone.library.setFavorite(mine, true)
        try await phone.sync(cloud)
        try await tablet.sync(cloud)
        XCTAssertTrue(tablet.library.isFavorite(theirs))

        phone.library.setFavorite(mine, false)
        XCTAssertFalse(phone.library.isFavorite(mine))
        try await phone.sync(cloud)
        XCTAssertFalse(phone.library.isFavorite(mine), "sync brought the favorite back")
        try await phone.sync(cloud)
        XCTAssertFalse(phone.library.isFavorite(mine))
        try await tablet.sync(cloud)
        XCTAssertFalse(tablet.library.isFavorite(theirs), "the other device follows")
        try await phone.sync(cloud)
        XCTAssertFalse(phone.library.isFavorite(mine))
    }
}
