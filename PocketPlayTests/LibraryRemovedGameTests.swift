// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Games whose file is deleted in the Files app: their states stay in the Files
/// app's States folder, their box art and title are kept for a while, both come
/// back with the file, and save sync forgets the game.
@MainActor
final class LibraryRemovedGameTests: XCTestCase {
    private var folder: URL!
    private var syncFolder: URL { folder.appendingPathComponent("Save Sync") }

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    private func makeLibrary() -> GameLibrary {
        GameLibrary(root: folder.appendingPathComponent("Library"), documents: folder.appendingPathComponent("Documents"),
                    syncStateFolder: syncFolder, looksUpArtwork: false)
    }

    /// A 32 KB Game Boy cartridge header with no program: enough to be recognised as a game.
    private func writeROM(named name: String, in library: GameLibrary) throws {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x100..<0x104, with: [0x00, 0xC3, 0x50, 0x01])
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])
        rom.replaceSubrange(0x134..<0x13C, with: Array("PPTEST".utf8) + [0, 0])
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        try Data(rom).write(to: library.romsFolder.appendingPathComponent(name))
    }

    func testStatesAndArtComeBackWithTheGameFile() throws {
        let library = makeLibrary()
        try writeROM(named: "Quest.gb", in: library)
        library.scanForNewGames()
        let game = try XCTUnwrap(library.games.first)
        library.rename(game, to: "My Quest")
        try Data("state".utf8).write(to: library.statesFolder(for: game).appendingPathComponent("slot-1.ss"))
        try Data("art".utf8).write(to: library.artworkURL(for: game))

        // Sync had agreed a record for it.
        var state = SyncState()
        state.records["Quest"] = RecordBaseline(version: 3, files: ["Quest.sav": "x"])
        state.aliases["Quest"] = "Quest [12345678]"
        let stateURL = SyncStateFiles(folder: syncFolder).url(service: "iCloud", account: "abc")
        try state.save(to: stateURL)

        // Deleted in the Files app.
        try FileManager.default.removeItem(at: library.romURL(for: game))
        library.scanForNewGames()
        XCTAssertTrue(library.games.isEmpty)
        let kept = library.removedFolder.appendingPathComponent("Quest.gb")
        XCTAssertTrue(FileManager.default.fileExists(atPath: kept.appendingPathComponent("artwork.png").path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.statesFolder.appendingPathComponent("Quest/slot-1.ss").path),
                      "states stay where the player can see them")
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.artworkURL(for: game).path))
        XCTAssertNil(SyncState.load(from: stateURL).records["Quest"], "sync forgets it")
        XCTAssertNil(SyncState.load(from: stateURL).aliases["Quest"])

        // Put back under the same name.
        try writeROM(named: "Quest.gb", in: library)
        library.scanForNewGames()
        let back = try XCTUnwrap(library.games.first)
        XCTAssertNotEqual(back.id, game.id)
        XCTAssertEqual(back.title, "My Quest")
        XCTAssertEqual(try Data(contentsOf: library.statesFolder(for: back).appendingPathComponent("slot-1.ss")), Data("state".utf8))
        XCTAssertEqual(try Data(contentsOf: library.artworkURL(for: back)), Data("art".utf8))
        XCTAssertFalse(FileManager.default.fileExists(atPath: kept.path))
    }

    func testRemovedGamesAreForgottenAfter30Days() throws {
        let library = makeLibrary()
        try writeROM(named: "Old.gb", in: library)
        try writeROM(named: "New.gb", in: library)
        library.scanForNewGames()
        for game in library.games {
            try Data("art".utf8).write(to: library.artworkURL(for: game))
        }
        try FileManager.default.removeItem(at: library.romsFolder.appendingPathComponent("Old.gb"))
        try FileManager.default.removeItem(at: library.romsFolder.appendingPathComponent("New.gb"))
        library.scanForNewGames()
        let old = library.removedFolder.appendingPathComponent("Old.gb")
        let new = library.removedFolder.appendingPathComponent("New.gb")
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path))

        library.pruneRemoved(now: Date().addingTimeInterval(29 * 24 * 3600))
        XCTAssertTrue(FileManager.default.fileExists(atPath: old.path), "kept for 30 days")
        library.pruneRemoved(now: Date().addingTimeInterval(31 * 24 * 3600))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: new.path))
    }

    func testDeletingInTheAppForgetsTheGameInSync() throws {
        let library = makeLibrary()
        try writeROM(named: "Quest.gb", in: library)
        library.scanForNewGames()
        let game = try XCTUnwrap(library.games.first)
        var state = SyncState()
        state.records["Quest"] = RecordBaseline(version: 3, files: [:])
        state.records["Other"] = RecordBaseline(version: 1, files: [:])
        let stateURL = SyncStateFiles(folder: syncFolder).url(service: "googleDrive", account: "abc")
        try state.save(to: stateURL)

        library.delete(game)
        XCTAssertNil(SyncState.load(from: stateURL).records["Quest"])
        XCTAssertNotNil(SyncState.load(from: stateURL).records["Other"])
    }

    func testChecksumMatchesTheArtworkLookup() throws {
        let library = makeLibrary()
        try writeROM(named: "Quest.gb", in: library)
        let url = library.romsFolder.appendingPathComponent("Quest.gb")
        let expected = String(format: "%08x", CRC32.checksum(try Data(contentsOf: url)))
        XCTAssertEqual(GameLibrary.romChecksum(of: url, platform: .gb), expected)
        XCTAssertEqual(expected.count, 8)
    }
}
