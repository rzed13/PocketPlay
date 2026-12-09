// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Syncs that skip what they can: the change marker, records-only listings,
/// the save fetched before a game with none starts, the first sync on a device.
@MainActor
final class QuickSyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("QuickSync-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func device(_ name: String) -> TestDevice { TestDevice(name, in: folder) }

    private func resetCounts() {
        cloud.puts = []; cloud.gets = []
        cloud.fullListings = 0; cloud.folderListings = 0; cloud.lookups = 0; cloud.walkedFolders = 0
    }

    /// One device on its own: after it syncs, a check is one small read and finds nothing to do.
    func testNothingChangedAnywhereNeedsOneSmallRead() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud)
        XCTAssertNotNil(try? Data(contentsOf: cloud.folder.appendingPathComponent("Changes.json")))
        XCTAssertNotNil(try? Data(contentsOf: cloud.folder.appendingPathComponent("Devices/Phone.json")))

        resetCounts()
        let needed = await phone.engine(cloud).needsSync()
        XCTAssertFalse(needed)
        XCTAssertEqual(cloud.fullListings + cloud.folderListings, 0, "no listing")
        XCTAssertEqual(cloud.gets, ["Changes.json"])
        XCTAssertTrue(cloud.puts.isEmpty)
    }

    func testChangeOnAnotherDeviceIsNoticed() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        let phoneQuiet = await phone.engine(cloud).needsSync()
        let tabletQuiet = await tablet.engine(cloud).needsSync()
        XCTAssertFalse(phoneQuiet)
        XCTAssertFalse(tabletQuiet)

        try tablet.writeSave([2], for: theirs)
        let tabletNeeds = await tablet.engine(cloud).needsSync()
        XCTAssertTrue(tabletNeeds, "changed here")
        _ = try await tablet.sync(cloud)
        let phoneNeeds = await phone.engine(cloud).needsSync()
        XCTAssertTrue(phoneNeeds, "changed on the tablet")
        _ = try await phone.sync(cloud)
        XCTAssertEqual(phone.save(of: mine), [2])
        let after = await phone.engine(cloud).needsSync()
        XCTAssertFalse(after)
    }

    func testDeletedHereOrMissingHereIsNoticed() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud)
        try FileManager.default.removeItem(at: phone.library.saveURL(for: game))
        let missing = await phone.engine(cloud).needsSync()
        XCTAssertTrue(missing)
        _ = try await phone.sync(cloud)
        XCTAssertEqual(phone.save(of: game), [1])
    }

    func testUnreadableMarkerMeansAProperSync() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud)
        try cloud.write(Data("not json".utf8), at: "Changes.json")
        let needed = await phone.engine(cloud).needsSync()
        XCTAssertTrue(needed)
        try FileManager.default.removeItem(at: cloud.folder.appendingPathComponent("Changes.json"))
        let neededWhenGone = await phone.engine(cloud).needsSync()
        XCTAssertTrue(neededWhenGone)
    }

    func testMarkerIsWrittenLast() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud)
        resetCounts()
        try phone.writeSave([2], for: game)
        _ = try await phone.sync(cloud)
        XCTAssertEqual(cloud.puts.last, "Changes.json")
        XCTAssertTrue(cloud.puts.contains("Records/save-\(game.sha1!).json"))
    }

    /// Another device's sync lands between this one's start and its marker: the next check looks properly.
    func testMarkerWrittenMeanwhileIsNotTakenAsSeen() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        try phone.writeSave([2], for: mine)
        let other = ChangeMarker(id: "other", deviceID: "Tablet", device: "Tablet", time: Date())
        cloud.beforeNextRecordCheck = { [cloud] in try cloud!.write(try other.encoded(), at: "Changes.json") }
        _ = try await phone.sync(cloud)
        _ = theirs
        let needed = await phone.engine(cloud).needsSync()
        XCTAssertTrue(needed)
    }

    func testQuickSyncListsOnlyRecords() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        for value in UInt8(1)...7 {
            try phone.writeSave([value], for: game)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(value))],
                                                  ofItemAtPath: phone.library.saveURL(for: game).path)
            _ = try await phone.sync(cloud)
        }
        XCTAssertEqual(cloud.fullListings, 0)
        XCTAssertEqual(cloud.files(in: "History/save-\(game.sha1!)").count, 5, "history still pruned")
        _ = try await phone.engine(cloud).run(full: true)
        XCTAssertEqual(cloud.fullListings, 1)
    }

    // MARK: Before a game starts

    /// A game with no save here gets the cloud's, from a records listing and the files it needs.
    func testGameWithNoSaveGetsTheCloudsFirst() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([4, 4], for: mine)
        let store = SaveStateStore(folder: phone.library.statesFolder(for: mine))
        try Data([9]).write(to: store.stateURL(1))
        _ = try await phone.sync(cloud)

        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        resetCounts()
        let report = try await tablet.engine(cloud).fetchNewer(game: theirs.sha1!)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertEqual(tablet.save(of: theirs), [4, 4])
        XCTAssertTrue(FileManager.default.fileExists(atPath: tablet.library.statesFolderURL(for: theirs).appendingPathComponent("slot-1.ss").path))
        XCTAssertEqual(cloud.fullListings, 0)
        XCTAssertEqual(cloud.folderListings, 1)
        XCTAssertTrue(cloud.puts.isEmpty)
    }

    func testFetchBeforeStartNeverSends() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        _ = try await phone.sync(cloud)
        try phone.writeSave([2], for: game)
        resetCounts()
        _ = try await phone.engine(cloud).fetchNewer(game: game.sha1!)
        XCTAssertTrue(cloud.puts.isEmpty)
        XCTAssertEqual(phone.save(of: game), [2])
        XCTAssertTrue(cloud.gets.isEmpty, "nothing new in the cloud, nothing read beyond the listing")
    }

    // MARK: First sync on a device

    func testNewDeviceGetsEverythingWithProgress() async throws {
        let phone = device("Phone")
        var games: [Game] = []
        for (i, name) in ["ALPHA", "BRAVO", "CHARLIE"].enumerated() {
            let game = try phone.addGame("\(name).gb", title: name)
            try phone.writeSave([UInt8(i + 1)], for: game)
            let store = SaveStateStore(folder: phone.library.statesFolder(for: game))
            try Data([UInt8(i + 10)]).write(to: store.stateURL(2))
            games.append(game)
        }
        _ = try await phone.sync(cloud, games: true)

        let fresh = device("Fresh")
        var engine = fresh.engine(cloud, games: true)
        XCTAssertFalse(engine.isSetUp())
        var steps: [(Int, Int)] = []
        engine.recordProgress = { steps.append(($0, $1)) }
        let report = try await engine.run()
        fresh.library.refreshFilesFolder()
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertEqual(steps.last?.0, 9)
        XCTAssertEqual(steps.last?.1, 9, "3 games, 3 saves, 3 states")
        XCTAssertTrue(engine.isSetUp())
        XCTAssertEqual(fresh.library.games.count, 3)
        for (i, game) in games.enumerated() {
            let here = try XCTUnwrap(fresh.library.game(sha1: game.sha1!))
            XCTAssertEqual(fresh.save(of: here), [UInt8(i + 1)])
        }
    }

    /// The record arrives before its files (iCloud brings them down separately):
    /// no error, no choice to make; the next sync finishes the job.
    func testRecordBeforeItsFilesIsFinishedLaterQuietly() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([7, 7], for: mine)
        _ = try await phone.sync(cloud)
        cloud.notArrived = Set(cloud.blobs)

        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        let report = try await tablet.sync(cloud)
        XCTAssertTrue(report.failed.isEmpty)
        XCTAssertTrue(report.conflicts.isEmpty)
        XCTAssertEqual(report.arriving, [theirs.title])
        XCTAssertNil(tablet.save(of: theirs))
        XCTAssertFalse(tablet.engine(cloud).isSetUp(), "set up only once everything is here")
        XCTAssertTrue(tablet.engine(cloud).conflicts().isEmpty)

        cloud.notArrived = []
        let next = try await tablet.sync(cloud)
        XCTAssertTrue(next.arriving.isEmpty)
        XCTAssertEqual(tablet.save(of: theirs), [7, 7])
        XCTAssertTrue(tablet.engine(cloud).isSetUp())
    }

    /// Choosing the other device's save while its files are still arriving
    /// waits a little, then says so plainly; nothing is lost and it can be chosen again.
    func testChoosingACopyStillArrivingSaysSo() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        try phone.writeSave([2], for: mine)
        try tablet.writeSave([3], for: theirs)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        let before = Set(cloud.files(in: "Files"))
        _ = before
        let newest = try XCTUnwrap(cloud.record(.save(mine.sha1!))?.files["sav"]?.blob)
        cloud.notArrived = [newest]
        do {
            _ = try await tablet.engine(cloud).resolve(game: theirs.sha1!, keeping: .keepCloud)
            XCTFail("should say it's still arriving")
        } catch SyncError.notYetHere {}
        XCTAssertEqual(tablet.save(of: theirs), [3], "untouched")
        cloud.notArrived = []
        _ = try await tablet.engine(cloud).resolve(game: theirs.sha1!, keeping: .keepCloud)
        XCTAssertEqual(tablet.save(of: theirs), [2])
    }

    // MARK: Download All

    func testDownloadAllWithGameSyncOff() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        for name in ["ALPHA", "BRAVO"] {
            let game = try phone.addGame("\(name).gb", title: name)
            try phone.writeSave([5], for: game)
        }
        _ = try await phone.sync(cloud, games: true)
        _ = try await tablet.sync(cloud)
        XCTAssertTrue(tablet.library.games.isEmpty, "Sync Games is off there")

        let records = try await tablet.engine(cloud).cloudGames().filter { $0.deletedAt == nil }
        XCTAssertEqual(records.count, 2)
        var engine = tablet.engine(cloud, games: true)
        engine.gameTransfersAllowed = true
        _ = try await engine.run(only: Set(records.map(\.key.identifier)))
        tablet.library.refreshFilesFolder()
        XCTAssertEqual(Set(tablet.library.games.map(\.romFileName)), ["ALPHA.gb", "BRAVO.gb"])
        XCTAssertEqual(tablet.library.games.compactMap { tablet.save(of: $0) }, [[5], [5]])
    }

    // MARK: Timings

    /// Requests and time with 50 ms per request, 20 games with a save and 3 states each.
    func testTimings() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        var games: [Game] = []
        for i in 0..<20 {
            let game = try phone.addGame("Game\(i).gb", title: "G\(i)")
            try phone.writeSave([UInt8(i), 1], for: game)
            let store = SaveStateStore(folder: phone.library.statesFolder(for: game))
            for slot in 1...3 { try Data([UInt8(slot)]).write(to: store.stateURL(slot)) }
            games.append(game)
        }
        for round in 0..<3 {
            for game in games { try phone.writeSave([UInt8(round), 2], for: game) }
            _ = try await phone.sync(cloud)
        }
        for i in 0..<20 { _ = try tablet.addGame("Game\(i).gb", title: "G\(i)") }
        _ = try await tablet.sync(cloud)
        cloud.latency = 0.05
        let target = games[7].sha1!

        func measure(_ label: String, _ work: () async throws -> Void) async rethrows {
            resetCounts()
            let start = Date()
            try await work()
            print("TIMING \(label): \(Int(Date().timeIntervalSince(start) * 1000)) ms, \(cloud.requests) requests")
        }
        // What 0.3.0 did before every game start: a sync of that game from a full walk of the cloud.
        try await measure("before: full background sync, nothing changed") { _ = try await tablet.engine(cloud).run(full: true) }
        try await measure("before: check at every game start (full walk)") { _ = try await tablet.engine(cloud).run(only: [target], full: true) }
        try await measure("after: game start with a save here") { /* starts at once, nothing asked */ }
        try await measure("after: background check, nothing changed") { _ = await tablet.engine(cloud).needsSync() }
        cloud.latency = 0
        try phone.writeSave([9, 9], for: games[7])
        _ = try await phone.sync(cloud)
        cloud.latency = 0.05
        try await measure("after: background check, another device changed one game") { _ = await tablet.engine(cloud).needsSync() }
        try await measure("after: quick background sync fetching that game") { _ = try await tablet.engine(cloud).run() }
        try await measure("after: game with no save here, fetched first") {
            try FileManager.default.removeItem(at: tablet.library.saveURL(for: tablet.library.game(sha1: target)!))
            _ = try await tablet.engine(cloud).fetchNewer(game: target)
        }
    }
}

/// Deleting a save or the save states from the library's game menu.
@MainActor
final class DeleteSaveTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("DeleteSave-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testDeletedSaveGoesEverywhereAndCanBeRestored() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1, 2], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.save(of: theirs), [1, 2])

        phone.library.deleteSave(of: mine)
        XCTAssertNil(phone.save(of: mine))
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Deleted/Quest/Quest.sav") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.library.savesFolder.appendingPathComponent("Quest.sav").path))
        _ = try await phone.sync(cloud)
        XCTAssertNotNil(cloud.record(.save(mine.sha1!))?.deletedAt)
        _ = try await tablet.sync(cloud)
        XCTAssertNil(tablet.save(of: theirs), "gone on the tablet too")
        XCTAssertTrue(tablet.backups.contains { $0.hasSuffix(".sav") }, "kept there too")

        // Not fetched back before a game starts, either.
        _ = try await tablet.engine(cloud).fetchNewer(game: theirs.sha1!)
        XCTAssertNil(tablet.save(of: theirs))

        let deleted = try await tablet.engine(cloud).deletedSavesAndStates()
        XCTAssertEqual(deleted.map(\.key), [.save(mine.sha1!)])
        let phoneEngine = phone.engine(cloud)
        let quiet = await phoneEngine.needsSync()
        XCTAssertFalse(quiet)
        try await tablet.engine(cloud).restore(game: theirs.sha1!, kinds: [.save])
        let noticed = await phoneEngine.needsSync()
        XCTAssertTrue(noticed, "the restore is noticed by the quick check")
        _ = try await tablet.sync(cloud)
        _ = try await phone.sync(cloud)
        XCTAssertEqual(tablet.save(of: theirs), [1, 2])
        XCTAssertEqual(phone.save(of: mine), [1, 2])
    }

    func testDeletedStatesGoEverywhere() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        let store = SaveStateStore(folder: phone.library.statesFolder(for: mine))
        try Data([1]).write(to: store.stateURL(1))
        try Data([2]).write(to: store.stateURL(4))
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.library.stateSlots(theirs), [1, 4])

        phone.library.deleteStates(of: mine)
        XCTAssertEqual(phone.library.stateSlots(mine), [])
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.library.stateSlots(theirs), [])

        try await tablet.engine(cloud).restore(game: theirs.sha1!, kinds: [.state])
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.library.stateSlots(theirs), [1, 4])
    }
}

/// Sync handles saves and states of games on this device only; ROMs come down
/// only when downloaded.
@MainActor
final class ROMsOnlyWhenDownloadedTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("ROMs-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    private func engine(_ device: TestDevice, upload: Bool, download: Bool = false) -> SyncEngine {
        var engine = device.engine(cloud)
        engine.uploadROMs = upload
        engine.downloadROMs = download
        return engine
    }

    func testSyncNeverDownloadsROMsOrTheirSaves() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let quest = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1, 2], for: quest)
        _ = try await engine(phone, upload: true).run()
        XCTAssertNotNil(cloud.record(.game(quest.sha1!)))

        // A plain sync on the tablet: nothing comes, the save stays in the cloud.
        _ = try await engine(tablet, upload: true).run()
        XCTAssertTrue(tablet.library.games.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: tablet.library.savesFolder.path)
            .filter { $0.hasSuffix(".sav") }.isEmpty)
        let setUp = await engine(tablet, upload: true).isSetUp()
        XCTAssertTrue(setUp, "set up with no games here")

        // Downloaded (ROMs › Download): the game and its save come together.
        _ = try await engine(tablet, upload: false, download: true).run(only: [quest.sha1!])
        let theirs = try XCTUnwrap(tablet.library.games.first)
        XCTAssertEqual(tablet.save(of: theirs), [1, 2])
    }

    func testRenameSyncsWithoutUploadingROMs() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        _ = try await engine(phone, upload: true).run()
        _ = try await engine(tablet, upload: false).run()

        tablet.library.rename(theirs, to: "Quest Tablet")
        _ = try await engine(tablet, upload: false).run()
        _ = try await engine(phone, upload: true).run()
        XCTAssertEqual(phone.library.games.first { $0.id == mine.id }?.title, "Quest Tablet")
        XCTAssertTrue(cloud.blobs.contains { $0.hasPrefix("Saves/Quest Tablet (") || $0.hasPrefix("ROMs/Quest Tablet (") })
    }

    func testNoROMUploadWhenOff() async throws {
        let tablet = TestDevice("Tablet", in: folder)
        let game = try tablet.addGame("Quest.gb", title: "QUEST")
        try tablet.writeSave([3], for: game)
        _ = try await engine(tablet, upload: false).run()
        XCTAssertNil(cloud.record(.game(game.sha1!)))
        XCTAssertFalse(cloud.blobs.contains { $0.hasPrefix("ROMs/") })
        XCTAssertNotNil(cloud.record(.save(game.sha1!)), "its save syncs all the same")
    }
}
