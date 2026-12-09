// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Files app and cloud folders named after the game as the player named it.
@MainActor
final class NamingTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Naming-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func device(_ name: String) -> TestDevice { TestDevice(name, in: folder) }
    private func exists(_ url: URL) -> Bool { FileManager.default.fileExists(atPath: url.path) }

    private func cloudFolders(_ top: String) -> [String] {
        cloud.files(in: top).filter { !$0.hasPrefix(".") }
    }

    func testRenamingRenamesTheFilesInTheFilesApp() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Pokemon Platinum.gb", title: "PLAT")
        try phone.writeSave([1], for: game)
        let store = SaveStateStore(folder: phone.library.statesFolder(for: game))
        try Data([2]).write(to: store.stateURL(1))
        phone.library.refreshFilesFolder()
        XCTAssertTrue(exists(phone.library.savesFolder.appendingPathComponent("Pokemon Platinum.sav")))

        phone.library.rename(phone.game("Pokemon Platinum.gb")!, to: "Platinum: Nuzlocke")
        let renamed = try XCTUnwrap(phone.library.game(sha1: game.sha1!))
        XCTAssertEqual(renamed.romFileName, "Platinum- Nuzlocke.gb")
        XCTAssertTrue(exists(phone.library.romsFolder.appendingPathComponent("Platinum- Nuzlocke.gb")))
        XCTAssertTrue(exists(phone.library.savesFolder.appendingPathComponent("Platinum- Nuzlocke.sav")))
        XCTAssertTrue(exists(phone.library.statesFolder.appendingPathComponent("Platinum- Nuzlocke/slot-1.ss")))
        XCTAssertFalse(exists(phone.library.romsFolder.appendingPathComponent("Pokemon Platinum.gb")))
        XCTAssertFalse(exists(phone.library.savesFolder.appendingPathComponent("Pokemon Platinum.sav")))
        XCTAssertFalse(exists(phone.library.statesFolder.appendingPathComponent("Pokemon Platinum")))
        XCTAssertEqual(phone.save(of: renamed), [1])
    }

    func testTwoGamesWithTheSameNameGetTheirHash() throws {
        let phone = device("Phone")
        let a = try phone.addGame("Alpha.gb", title: "ALPHA")
        _ = try phone.addGame("Bravo.gb", title: "BRAVO")
        phone.library.rename(phone.game("Bravo.gb")!, to: "Alpha")
        let names = Set(phone.library.games.map(\.romFileName))
        let b = phone.library.games.first { $0.id != a.id }!
        XCTAssertEqual(names, ["Alpha.gb", "Alpha (\(b.sha1!.prefix(6))).gb"])
    }

    func testCloudFoldersAreNamedAfterTheGame() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        let store = SaveStateStore(folder: phone.library.statesFolder(for: game))
        try Data([2]).write(to: store.stateURL(1))
        _ = try await phone.sync(cloud, games: true)
        let name = "Quest (\(game.sha1!.prefix(6)))"
        XCTAssertEqual(cloudFolders("ROMs"), [name])
        XCTAssertEqual(cloudFolders("Saves"), [name])
        XCTAssertEqual(cloudFolders("States"), [name])
    }

    /// Renamed on the phone: the cloud's folders are moved (nothing sent again),
    /// and the tablet, which was offline meanwhile, takes the new name when it syncs.
    func testRenameMovesCloudFoldersAndReachesAnOfflineDevice() async throws {
        let phone = device("Phone"), tablet = device("Tablet"), laptop = device("Laptop")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud, games: true)
        _ = try await tablet.sync(cloud, games: true)
        _ = try await laptop.sync(cloud, games: true)

        phone.library.rename(phone.library.game(sha1: game.sha1!)!, to: "Quest Hard Mode")
        try phone.writeSave([2], for: phone.library.game(sha1: game.sha1!)!)
        cloud.puts = []
        _ = try await phone.sync(cloud, games: true)
        let name = "Quest Hard Mode (\(game.sha1!.prefix(6)))"
        XCTAssertEqual(cloudFolders("ROMs"), [name])
        XCTAssertEqual(cloudFolders("Saves"), [name])
        XCTAssertFalse(cloud.puts.contains { $0.hasPrefix("ROMs/") }, "the game file isn't sent again")

        // The laptop syncs now; the tablet was offline and syncs later.
        _ = try await laptop.sync(cloud, games: true)
        let onLaptop = try XCTUnwrap(laptop.library.game(sha1: game.sha1!))
        XCTAssertEqual(onLaptop.title, "Quest Hard Mode")
        XCTAssertEqual(laptop.save(of: onLaptop), [2])
        XCTAssertTrue(exists(laptop.library.romsFolder.appendingPathComponent("Quest Hard Mode.gb")))
        XCTAssertTrue(exists(laptop.library.savesFolder.appendingPathComponent("Quest Hard Mode.sav")))

        _ = try await tablet.sync(cloud, games: true)
        let onTablet = try XCTUnwrap(tablet.library.game(sha1: game.sha1!))
        XCTAssertEqual(onTablet.title, "Quest Hard Mode")
        XCTAssertEqual(tablet.save(of: onTablet), [2])

        // Saves still go both ways, into the renamed folder.
        try tablet.writeSave([3], for: onTablet)
        _ = try await tablet.sync(cloud, games: true)
        _ = try await phone.sync(cloud, games: true)
        XCTAssertEqual(phone.save(of: phone.library.game(sha1: game.sha1!)!), [3])
        XCTAssertEqual(cloudFolders("Saves"), [name])
        XCTAssertTrue(laptop.engine(cloud).conflicts().isEmpty)
        XCTAssertTrue(tablet.engine(cloud).conflicts().isEmpty)
    }

    /// Renamed differently on two devices before either synced: the usual choice
    /// decides, and the folders follow the name kept.
    func testTwoRenamesFollowTheOneKept() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud, games: true)
        _ = try await tablet.sync(cloud, games: true)

        phone.library.rename(phone.library.game(sha1: game.sha1!)!, to: "Alpha")
        tablet.library.rename(tablet.library.game(sha1: game.sha1!)!, to: "Bravo")
        _ = try await phone.sync(cloud, games: true)
        let report = try await tablet.sync(cloud, games: true)
        XCTAssertEqual(report.conflicts.map(\.key), [.game(game.sha1!)])

        _ = try await tablet.engine(cloud, games: true).resolve(game: game.sha1!, keeping: .keepCloud)
        tablet.library.refreshFilesFolder()
        XCTAssertEqual(tablet.library.game(sha1: game.sha1!)?.title, "Alpha")
        let name = "Alpha (\(game.sha1!.prefix(6)))"
        XCTAssertEqual(cloudFolders("ROMs"), [name])
        XCTAssertEqual(cloudFolders("Saves"), [name])
        _ = try await phone.sync(cloud, games: true)
        XCTAssertEqual(phone.library.game(sha1: game.sha1!)?.title, "Alpha")
        XCTAssertEqual(phone.save(of: phone.library.game(sha1: game.sha1!)!), [1])
    }

    /// With Sync Games off, a device that hasn't heard of a rename sends into the
    /// game's folder as it is now, never a second one.
    func testStaleNameNeverStartsASecondFolder() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        phone.library.rename(phone.library.game(sha1: mine.sha1!)!, to: "Renamed")
        _ = try await phone.sync(cloud)
        let name = "Renamed (\(mine.sha1!.prefix(6)))"
        XCTAssertEqual(cloudFolders("Saves"), [name])

        try tablet.writeSave([2], for: theirs)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(cloudFolders("Saves"), [name])
        _ = try await phone.sync(cloud)
        XCTAssertEqual(phone.save(of: phone.library.game(sha1: mine.sha1!)!), [2])
    }

    /// Records from before (files in "Files/") still sync.
    func testOldLayoutStillReads() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([5, 5], for: mine)
        _ = try await phone.sync(cloud)
        // Rewrite it as 0.3.0 left it.
        let key = RecordKey.save(mine.sha1!)
        var record = try XCTUnwrap(cloud.record(key))
        let entry = record.files["sav"]!
        let old = "Files/\(key)-sav-\(entry.hash.prefix(20))"
        try cloud.write(try Data(contentsOf: cloud.folder.appendingPathComponent(entry.blob)), at: old)
        try FileManager.default.removeItem(at: cloud.folder.appendingPathComponent(entry.blob))
        record.files["sav"]!.blob = old
        try cloud.write(try record.encoded(), at: key.recordPath)

        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.save(of: theirs), [5, 5])
    }

    // MARK: Saves added in the Files app

    func testSaveNamedLooselyIsStillMatched() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Pokemon Platinum.gb", title: "PLAT")
        try Data([8, 8]).write(to: phone.library.savesFolder.appendingPathComponent("Pokémon - Platinum (USA) [!].SAV"))
        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.save(of: game), [8, 8])
        XCTAssertTrue(phone.library.unmatchedSaves.isEmpty)
    }

    func testRetroArchSaveIsMatched() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try Data([6]).write(to: phone.library.savesFolder.appendingPathComponent("quest.srm"))
        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.save(of: game), [6])
    }

    func testSaveMatchingNoGameIsAskedAbout() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        let dropped = phone.library.savesFolder.appendingPathComponent("My Old Save.sav")
        try Data([4, 2]).write(to: dropped)
        phone.library.refreshFilesFolder()
        XCTAssertNil(phone.save(of: game), "not guessed")
        XCTAssertEqual(phone.library.unmatchedSaves.map(\.lastPathComponent), ["My Old Save.sav"])
        phone.library.assignSave(phone.library.unmatchedSaves[0], to: game)
        XCTAssertEqual(phone.save(of: game), [4, 2])
        XCTAssertTrue(phone.library.unmatchedSaves.isEmpty)
    }
}
