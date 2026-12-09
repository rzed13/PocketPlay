// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// A cloud folder in a local directory. Revisions change on every write.
final class FolderCloud: SyncCloud {
    let folder: URL
    var puts: [String] = []
    var gets: [String] = []
    /// Requests of each kind, for checking how little a quick sync asks for.
    var fullListings = 0, folderListings = 0, lookups = 0, walkedFolders = 0
    /// Every request waits this long, as a network would.
    var latency: TimeInterval = 0
    /// Files that exist but this device can't see yet (another device's upload still arriving).
    var notArrived: Set<String> = []
    var requests: Int { walkedFolders + folderListings + lookups + gets.count + puts.count }
    /// Runs once, at the next look at a record file (the check just before a record is written).
    var beforeNextRecordCheck: (() throws -> Void)?
    private var generations: [String: Int] = [:]

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func wait() async {
        if latency > 0 { try? await Task.sleep(nanoseconds: UInt64(latency * 1_000_000_000)) }
    }

    private func remote(_ path: String) -> RemoteSave? {
        if notArrived.contains(path) { return nil }
        let url = folder.appendingPathComponent(path)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey, .isDirectoryKey]),
              values.isDirectory != true else { return nil }
        return RemoteSave(name: path, modified: values.contentModificationDate ?? Date(), id: path,
                          revision: "\(path)#\(generations[path, default: 0])", size: Int64(values.fileSize ?? 0))
    }

    func listAll() async throws -> [RemoteSave] {
        fullListings += 1
        guard let walker = FileManager.default.enumerator(atPath: folder.path) else { return [] }
        let paths = walker.allObjects as? [String] ?? []
        // A walk costs one request per folder, as on Google Drive.
        let folders = 1 + paths.filter { (try? folder.appendingPathComponent($0).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true }.count
        walkedFolders += folders
        for _ in 0..<folders { await wait() }
        return paths.compactMap(remote)
    }

    func list(_ subfolder: String) async throws -> [RemoteSave] {
        folderListings += 1
        await wait()
        let names = (try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(subfolder).path)) ?? []
        return names.compactMap { remote(subfolder + "/" + $0) }
    }

    func remoteFile(at path: String) async throws -> RemoteSave? {
        lookups += 1
        await wait()
        if path.hasPrefix("Records/"), let hook = beforeNextRecordCheck {
            beforeNextRecordCheck = nil
            try hook()
        }
        return remote(path)
    }

    func put(_ local: URL, as path: String, replacing existing: RemoteSave?,
             progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        puts.append(path)
        await wait()
        try replaceFile(at: folder.appendingPathComponent(path), with: local)
        generations[path, default: 0] += 1
        let stored = remote(path)!
        progress(stored.size ?? 0)
        return stored
    }

    func get(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        gets.append(remote.name)
        await wait()
        if notArrived.contains(remote.name) { throw SyncError.notYetHere }
        try replaceFile(at: local, with: folder.appendingPathComponent(remote.id))
        progress(remote.size ?? 0)
    }

    func delete(_ remote: RemoteSave) async throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(remote.id))
        generations[remote.name, default: 0] += 1
    }

    var moves: [(String, String)] = []

    func move(_ path: String, to newPath: String) async throws {
        moves.append((path, newPath))
        await wait()
        let fm = FileManager.default
        let source = folder.appendingPathComponent(path), destination = folder.appendingPathComponent(newPath)
        guard fm.fileExists(atPath: source.path) else { return }
        var isFolder: ObjCBool = false
        if fm.fileExists(atPath: destination.path, isDirectory: &isFolder), isFolder.boolValue {
            for name in try fm.contentsOfDirectory(atPath: source.path) {
                try await move(path + "/" + name, to: newPath + "/" + name)
            }
            try? fm.removeItem(at: source)
            return
        }
        try fm.createDirectory(at: destination.deletingLastPathComponent(), withIntermediateDirectories: true)
        try fm.moveItem(at: source, to: destination)
    }

    /// Every content file (under ROMs, Saves and States), as paths.
    var blobs: [String] {
        ["ROMs", "Saves", "States"].flatMap { top -> [String] in
            guard let walker = FileManager.default.enumerator(atPath: folder.appendingPathComponent(top).path) else { return [] }
            return (walker.allObjects as? [String] ?? []).map { "\(top)/\($0)" }
                .filter { (try? folder.appendingPathComponent($0).resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == false }
        }.sorted()
    }

    /// Writes a file as another device would.
    func write(_ data: Data, at path: String) throws {
        let url = folder.appendingPathComponent(path)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url)
        generations[path, default: 0] += 1
    }

    func record(_ key: RecordKey) -> RemoteRecord? {
        (try? Data(contentsOf: folder.appendingPathComponent(key.recordPath))).flatMap(RemoteRecord.decode)
    }

    func files(in subfolder: String) -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent(subfolder).path)) ?? []).sorted()
    }
}

/// One device: its library, its pending deletes and its sync memory.
@MainActor
final class TestDevice {
    let name: String
    let folder: URL
    let library: GameLibrary
    let deletions: PendingDeletions

    init(_ name: String, in parent: URL, migrateNow: Bool = true) {
        self.name = name
        folder = parent.appendingPathComponent(name)
        deletions = PendingDeletions(url: folder.appendingPathComponent("deletions.json"))
        library = GameLibrary(root: folder.appendingPathComponent("Library"), documents: folder.appendingPathComponent("Documents"),
                              deletions: deletions, looksUpArtwork: false, migrateNow: migrateNow)
    }

    func engine(_ cloud: SyncCloud, games: Bool = false) -> SyncEngine {
        var engine = SyncEngine(cloud: cloud, library: LibrarySyncAdapter(library: library),
                                storeURL: folder.appendingPathComponent("store.json"),
                                backupsFolder: library.backupsFolder, deletions: deletions, deviceName: name)
        // games: uploads this device's ROMs and downloads the cloud's (as Download All does).
        engine.uploadROMs = games
        engine.downloadROMs = games
        engine.deviceID = name
        engine.freeSpace = { 100 << 30 }
        return engine
    }

    @discardableResult
    func sync(_ cloud: SyncCloud, games: Bool = false) async throws -> SyncReport {
        let report = try await engine(cloud, games: games).run()
        library.refreshFilesFolder()
        return report
    }

    /// Adds a game the way the player does: dropped into ROMs/ in the Files app.
    @discardableResult
    func addGame(_ fileName: String, title: String) throws -> Game {
        try TestDevice.rom(title: title).write(to: library.romsFolder.appendingPathComponent(fileName))
        library.refreshFilesFolder()
        return try XCTUnwrap(library.games.first { $0.romFileName == fileName } ?? library.games.last)
    }

    func game(_ fileName: String) -> Game? { library.games.first { $0.romFileName == fileName } }

    func writeSave(_ bytes: [UInt8], for game: Game) throws {
        try Data(bytes).write(to: library.saveURL(for: game))
    }

    func save(of game: Game) -> [UInt8]? {
        (try? Data(contentsOf: library.saveURL(for: game))).map(Array.init)
    }

    /// The .sav files the Files app shows in Saves/ (backups left out).
    var visibleSaves: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: library.savesFolder.path)) ?? [])
            .filter { $0.hasSuffix(".sav") }.sorted()
    }

    /// Everything under Saves › Sync Backups, as relative paths.
    var backups: [String] {
        guard let walker = FileManager.default.enumerator(atPath: library.backupsFolder.path) else { return [] }
        return (walker.allObjects as? [String] ?? []).filter { !$0.hasPrefix(".") }
    }

    /// A small Game Boy cartridge; `title` makes each game's contents (and SHA-1) different.
    static func rom(title: String) -> Data {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])
        let name = Array(title.utf8.prefix(8))
        rom.replaceSubrange(0x134..<(0x134 + name.count), with: name)
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        return Data(rom)
    }
}

@MainActor
final class SyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("SyncTests-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws {
        let fm = FileManager.default
        if let walker = fm.enumerator(atPath: folder.path) {
            for case let path as String in walker {
                try? fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: folder.appendingPathComponent(path).path)
            }
        }
        try? fm.removeItem(at: folder)
    }

    private func device(_ name: String) -> TestDevice { TestDevice(name, in: folder) }

    // MARK: The four bugs found on the iPhone

    /// Bug: after the ROMs folder was deleted, sync fetched the game again as
    /// "…Platinum… 2" (its name on the other device), and the game got a second
    /// .sav named after that, beside the old one.
    func testGameNamedDifferentlyElsewhereNeverGetsASecondSave() async throws {
        let tablet = device("Tablet"), phone = device("Phone")
        let theirs = try tablet.addGame("Quest 2.gb", title: "QUEST")
        _ = try await tablet.sync(cloud, games: true)

        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1, 2, 3, 4], for: mine)
        XCTAssertEqual(mine.sha1, theirs.sha1, "the same game file is the same game")
        _ = try await phone.sync(cloud, games: true)

        // The player deletes the whole ROMs folder in the Files app, then syncs.
        try FileManager.default.removeItem(at: phone.library.romsFolder)
        try FileManager.default.createDirectory(at: phone.library.romsFolder, withIntermediateDirectories: true)
        phone.library.refreshFilesFolder()
        _ = try await phone.sync(cloud, games: true)

        XCTAssertEqual(phone.library.games.count, 1, "deleting in the Files app doesn't delete the game; nothing is fetched twice")
        XCTAssertEqual(phone.visibleSaves, ["Quest.sav"], "one save, under the name the player knows")
        XCTAssertEqual(phone.save(of: mine), [1, 2, 3, 4])
        XCTAssertTrue(FileManager.default.fileExists(atPath: phone.library.romsFolder.appendingPathComponent("Quest.gb").path),
                      "shown in the Files app again")

        // The same game dropped in again under yet another name isn't added twice.
        try TestDevice.rom(title: "QUEST").write(to: phone.library.romsFolder.appendingPathComponent("Quest copy.gb"))
        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.library.games.count, 1)

        // A new device gets the game once, under the sender's name, with the save keyed to it.
        let fresh = device("Fresh")
        _ = try await fresh.sync(cloud, games: true)
        XCTAssertEqual(fresh.library.games.map(\.romFileName), ["Quest 2.gb"])
        XCTAssertEqual(fresh.save(of: fresh.library.games[0]), [1, 2, 3, 4])
        XCTAssertEqual(fresh.visibleSaves, ["Quest 2.sav"])
    }

    /// Bug: with the local save gone, sync sent an empty record over the
    /// cloud's, so the save could never be fetched back.
    func testMissingSaveIsFetchedNeverSentEmpty() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([9, 9, 9], for: game)
        try FileManager.default.createDirectory(at: phone.library.statesFolder(for: game), withIntermediateDirectories: true)
        try Data([7]).write(to: phone.library.statesFolder(for: game).appendingPathComponent("slot-2.ss"))
        _ = try await phone.sync(cloud)
        let sha1 = try XCTUnwrap(game.sha1)
        let before = try XCTUnwrap(cloud.record(.save(sha1)))

        // Everything goes missing on the phone (as when the Saves and States folders were deleted).
        try FileManager.default.removeItem(at: phone.library.saveURL(for: game))
        try FileManager.default.removeItem(at: phone.library.statesFolderURL(for: game))
        let report = try await phone.sync(cloud)

        XCTAssertEqual(cloud.record(.save(sha1)), before, "the cloud's record isn't touched")
        XCTAssertNotNil(cloud.record(.state(sha1, slot: 2))?.files["ss"])
        XCTAssertTrue(report.sent.isEmpty)
        XCTAssertEqual(phone.save(of: game), [9, 9, 9], "fetched back")
        XCTAssertEqual(try Data(contentsOf: phone.library.statesFolderURL(for: game).appendingPathComponent("slot-2.ss")), Data([7]))
    }

    /// Bug: a game started with no save made a blank one, and sync sent it over
    /// the cloud's real save.
    func testBlankSaveNeverReplacesTheCloudSave() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([5, 6, 7, 8], for: game)
        _ = try await phone.sync(cloud)
        let sha1 = try XCTUnwrap(game.sha1)
        let before = try XCTUnwrap(cloud.record(.save(sha1)))

        // A device that never synced, with the game and a blank save the game just made.
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try tablet.writeSave([UInt8](repeating: 0xFF, count: 32), for: theirs)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(cloud.record(.save(sha1)), before)
        XCTAssertEqual(tablet.save(of: theirs), [5, 6, 7, 8], "the cloud's save replaces the blank one")
        XCTAssertTrue(tablet.backups.contains { $0.hasSuffix(".sav") }, "the blank one is kept anyway")

        // The same after it has synced once: a blank save is never progress.
        try tablet.writeSave([UInt8](repeating: 0x00, count: 32), for: theirs)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(cloud.record(.save(sha1)), before)
        XCTAssertEqual(tablet.save(of: theirs), [5, 6, 7, 8])

        // A real but different save on a device with no history asks; it isn't sent.
        let other = device("Other")
        let third = try other.addGame("Quest.gb", title: "QUEST")
        try other.writeSave([1, 1, 1, 1], for: third)
        let report = try await other.sync(cloud)
        XCTAssertEqual(report.conflicts.map(\.key), [.save(sha1)])
        XCTAssertEqual(cloud.record(.save(sha1)), before)
        XCTAssertEqual(other.save(of: third), [1, 1, 1, 1], "neither copy is touched until the player chooses")
    }

    /// Bug: the cloud's folders (<Game>/<Game>.sav, States/, manifest.json) copied
    /// into Saves/ in the Files app weren't recognised.
    func testCloudFolderDroppedIntoSavesIsImported() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Pokemon Red.gb", title: "RED")
        let dropped = phone.library.savesFolder.appendingPathComponent("Pokemon Red", isDirectory: true)
        try FileManager.default.createDirectory(at: dropped.appendingPathComponent("States"), withIntermediateDirectories: true)
        try Data([3, 1, 4]).write(to: dropped.appendingPathComponent("Pokemon Red.sav"))
        try Data([2, 7]).write(to: dropped.appendingPathComponent("States/resume.ss"))
        try Data("{}".utf8).write(to: dropped.appendingPathComponent("manifest.json"))

        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.save(of: game), [3, 1, 4])
        XCTAssertEqual(try Data(contentsOf: phone.library.statesFolderURL(for: game).appendingPathComponent("slot-0.ss")), Data([2, 7]))
        XCTAssertFalse(FileManager.default.fileExists(atPath: dropped.path), "moved out of the way…")
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Pokemon Red/Pokemon Red.sav") }, "…to Sync Backups")
        XCTAssertEqual(phone.visibleSaves, ["Pokemon Red.sav"])

        // A second copy ("Saves 2", as the Files app names it) with a different save
        // doesn't replace the one there: the player chooses.
        let copy = phone.library.documents.appendingPathComponent("Saves 2/Pokemon Red", isDirectory: true)
        try FileManager.default.createDirectory(at: copy, withIntermediateDirectories: true)
        try Data([6, 6, 6]).write(to: copy.appendingPathComponent("Pokemon Red.sav"))
        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.save(of: game), [3, 1, 4])
        XCTAssertEqual(phone.library.pendingSaveImports.map(\.gameID), [game.sha1!])
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.library.documents.appendingPathComponent("Saves 2").path))

        XCTAssertTrue(phone.library.resolveImport(phone.library.pendingSaveImports[0], useImported: true))
        XCTAssertEqual(phone.save(of: game), [6, 6, 6])
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Replaced - Pokemon Red.sav") })
        XCTAssertTrue(phone.library.pendingSaveImports.isEmpty)
    }

    /// A save copied over the one in Saves/ (Files' Replace) is a drop like any other.
    func testSaveReplacedInFilesAppAsks() throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: game)
        phone.library.refreshFilesFolder()
        let shown = phone.library.savesFolder.appendingPathComponent("Quest.sav")
        XCTAssertEqual(try Data(contentsOf: shown), Data([1]), "the Files app shows the save")
        try FileManager.default.removeItem(at: shown)
        try Data([2]).write(to: shown)
        phone.library.refreshFilesFolder()
        XCTAssertEqual(phone.save(of: game), [1])
        XCTAssertEqual(phone.library.pendingSaveImports.count, 1)
        phone.library.resolveImport(phone.library.pendingSaveImports[0], useImported: false)
        XCTAssertEqual(phone.save(of: game), [1])
        XCTAssertEqual(try Data(contentsOf: shown), Data([1]))
    }

    // MARK: Two devices

    func testChangesGoBothWays() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.save(of: theirs), [1])

        try tablet.writeSave([2], for: theirs)
        let sent = try await tablet.sync(cloud)
        XCTAssertEqual(sent.sent, [theirs.title])
        _ = try await phone.sync(cloud)
        XCTAssertEqual(phone.save(of: mine), [2])
        XCTAssertEqual(cloud.record(.save(mine.sha1!))?.version, 2)
        XCTAssertEqual(cloud.files(in: "History/save-\(mine.sha1!)"), ["v1.json"], "the version replaced is kept")
    }

    func testBothChangedIsAConflictUntilChosen() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)

        try phone.writeSave([2], for: mine)
        try tablet.writeSave([3], for: theirs)
        _ = try await phone.sync(cloud)
        let report = try await tablet.sync(cloud)
        XCTAssertEqual(report.conflicts.count, 1)
        XCTAssertEqual(tablet.save(of: theirs), [3])
        XCTAssertEqual(cloud.record(.save(mine.sha1!))?.device, "Phone")

        _ = try await tablet.engine(cloud).resolve(game: theirs.sha1!, keeping: .keepCloud)
        XCTAssertEqual(tablet.save(of: theirs), [2])
        XCTAssertTrue(tablet.backups.contains { $0.hasSuffix(".sav") }, "the tablet's copy is kept")
        XCTAssertTrue(tablet.engine(cloud).conflicts().isEmpty)

        // Choosing this device's copy instead sends it; the cloud keeps the other in History.
        try phone.writeSave([4], for: mine)
        try tablet.writeSave([5], for: theirs)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        _ = try await tablet.engine(cloud).resolve(game: theirs.sha1!, keeping: .keepLocal)
        let record = try XCTUnwrap(cloud.record(.save(mine.sha1!)))
        XCTAssertEqual(record.device, "Tablet")
        _ = try await phone.sync(cloud)
        XCTAssertEqual(phone.save(of: mine), [5])
        XCTAssertTrue(cloud.files(in: "History/save-\(mine.sha1!)").contains("v\(record.version - 1).json"))
    }

    /// Another device writes the record between this one's check and its write:
    /// this one stops, and nothing it read is lost.
    func testTwoDevicesRacing() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)

        try phone.writeSave([2], for: mine)
        try tablet.writeSave([3], for: theirs)
        // The tablet's sync is held at its last look; the phone's lands first.
        let key = RecordKey.save(mine.sha1!)
        let tabletEngine = tablet.engine(cloud)
        cloud.beforeNextRecordCheck = { [cloud] in
            var record = cloud!.record(key)!
            record.version += 1
            record.device = "Phone"
            record.metadata["changed"] = "elsewhere"   // different contents, as another device's save
            try cloud!.write(try record.encoded(), at: key.recordPath)
        }
        let report = try await tabletEngine.run()
        XCTAssertTrue(report.sent.isEmpty, "not written over the record that landed meanwhile")
        XCTAssertEqual(cloud.record(key)?.device, "Phone")
        let next = try await tablet.sync(cloud)
        XCTAssertEqual(next.conflicts.map(\.key), [key], "next time it's seen as changed on both")
        XCTAssertEqual(tablet.save(of: theirs), [3])
    }

    // MARK: Deleting

    func testDeletingAGameDeletesItEverywhereAndCanBeRestored() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1, 2], for: mine)
        _ = try await phone.sync(cloud, games: true)
        _ = try await tablet.sync(cloud, games: true)
        XCTAssertEqual(tablet.library.games.count, 1)
        let sha1 = mine.sha1!

        phone.library.delete(mine)
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Quest.sav") }, "the save is kept here first")
        _ = try await phone.sync(cloud, games: true)
        XCTAssertNotNil(cloud.record(.game(sha1))?.deletedAt)
        XCTAssertNotNil(cloud.record(.save(sha1))?.deletedAt)

        let report = try await tablet.sync(cloud, games: true)
        XCTAssertTrue(tablet.library.games.isEmpty)
        XCTAssertFalse(report.deletedHere.isEmpty)
        XCTAssertTrue(tablet.backups.contains { $0.hasSuffix(".sav") }, "and kept on the other device too")

        // Restored from Recently Deleted: back on both, with its save.
        try await tablet.engine(cloud, games: true).restore(game: sha1)
        _ = try await tablet.sync(cloud, games: true)
        _ = try await phone.sync(cloud, games: true)
        XCTAssertEqual(tablet.library.games.count, 1)
        XCTAssertEqual(phone.library.games.count, 1)
        XCTAssertEqual(tablet.save(of: tablet.library.games[0]), [1, 2])
        XCTAssertEqual(phone.save(of: phone.library.games[0]), [1, 2])
    }

    func testDeletingAStateDeletesItEverywhere() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        let store = SaveStateStore(folder: phone.library.statesFolder(for: mine))
        try Data([1]).write(to: store.stateURL(3))
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        let slot = tablet.library.statesFolderURL(for: theirs).appendingPathComponent("slot-3.ss")
        XCTAssertTrue(FileManager.default.fileExists(atPath: slot.path))

        store.delete(3)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)
        XCTAssertFalse(FileManager.default.fileExists(atPath: slot.path))
        XCTAssertTrue(tablet.backups.contains { $0.contains("State 3") })
    }

    // MARK: History

    func testCloudKeepsTheLastFiveVersions() async throws {
        let phone = device("Phone")
        let game = try phone.addGame("Quest.gb", title: "QUEST")
        for value in UInt8(1)...8 {
            try phone.writeSave([value, value], for: game)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSinceNow: Double(value))],
                                                  ofItemAtPath: phone.library.saveURL(for: game).path)
            _ = try await phone.sync(cloud)
        }
        let key = RecordKey.save(game.sha1!)
        XCTAssertEqual(cloud.record(key)?.version, 8)
        XCTAssertEqual(cloud.files(in: "History/\(key)"), ["v3.json", "v4.json", "v5.json", "v6.json", "v7.json"])
        let blobs = cloud.blobs.filter { $0.hasPrefix("Saves/") }
        XCTAssertEqual(blobs.count, 6, "the current file and the five before it")
        XCTAssertTrue(blobs.allSatisfy { $0.hasPrefix("Saves/Quest (\(game.sha1!.prefix(6)))/save-") }, "\(blobs)")
    }

    // MARK: Moving from the earlier layout

    /// Writes a library as an earlier build left it: files named after the game in the Files app folders.
    private func legacyDevice(_ name: String, games: [(file: String, title: String, save: [UInt8]?, saved: Date)]) throws -> URL {
        let root = folder.appendingPathComponent(name)
        let documents = root.appendingPathComponent("Documents"), library = root.appendingPathComponent("Library")
        let fm = FileManager.default
        for sub in ["ROMs", "Saves", "States"] {
            try fm.createDirectory(at: documents.appendingPathComponent(sub), withIntermediateDirectories: true)
        }
        try fm.createDirectory(at: library, withIntermediateDirectories: true)
        var list: [Game] = []
        for entry in games {
            try TestDevice.rom(title: entry.title).write(to: documents.appendingPathComponent("ROMs/\(entry.file)"))
            let base = (entry.file as NSString).deletingPathExtension
            if let save = entry.save {
                let url = documents.appendingPathComponent("Saves/\(base).sav")
                try Data(save).write(to: url)
                try fm.setAttributes([.modificationDate: entry.saved], ofItemAtPath: url.path)
                try fm.createDirectory(at: documents.appendingPathComponent("States/\(base)"), withIntermediateDirectories: true)
                try Data(save.reversed()).write(to: documents.appendingPathComponent("States/\(base)/slot-1.ss"))
            }
            list.append(Game(id: UUID(), title: base, platform: .gb, romFileName: entry.file, dateAdded: Date(), lastPlayed: nil))
        }
        try JSONEncoder().encode(list).write(to: library.appendingPathComponent("library.json"))
        return root
    }

    func testMigrationMovesGamesWithoutCopying() throws {
        let root = try legacyDevice("Old", games: [("Quest.gb", "QUEST", [4, 2], Date())])
        let rom = root.appendingPathComponent("Documents/ROMs/Quest.gb")
        let romInode = GameLibrary.inode(rom)
        let phone = TestDevice("Old", in: folder)
        let game = try XCTUnwrap(phone.library.games.first)
        XCTAssertEqual(game.sha1, try FileHash.sha1(of: rom))
        XCTAssertEqual(GameLibrary.inode(phone.library.romURL(for: game)), romInode, "linked, not copied")
        XCTAssertEqual(phone.save(of: game), [4, 2])
        XCTAssertEqual(try Data(contentsOf: phone.library.statesFolderURL(for: game).appendingPathComponent("slot-1.ss")), Data([2, 4]))
        XCTAssertEqual(phone.visibleSaves, ["Quest.sav"], "the Files app shows the same as before")
        XCTAssertTrue(FileManager.default.fileExists(atPath: rom.path))
        XCTAssertTrue(phone.backups.isEmpty)
    }

    func testMigrationMergesDuplicatesKeepingTheNewestSave() throws {
        _ = try legacyDevice("Old", games: [("Quest.gb", "QUEST", [1], Date(timeIntervalSinceNow: -3600)),
                                            ("Quest 2.gb", "QUEST", [2], Date())])
        let phone = TestDevice("Old", in: folder)
        XCTAssertEqual(phone.library.games.map(\.romFileName), ["Quest 2.gb"])
        XCTAssertEqual(phone.save(of: phone.library.games[0]), [2])
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Quest.gb/Quest.sav") }, "the other's save is kept")
        XCTAssertTrue(phone.backups.contains { $0.hasSuffix("Quest.gb/States/slot-1.ss") })
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.library.romsFolder.appendingPathComponent("Quest.gb").path))
    }

    func testMigrationThatFailsLeavesEverythingAsItWas() throws {
        let root = try legacyDevice("Old", games: [("Quest.gb", "QUEST", [7], Date())])
        let store = root.appendingPathComponent("Library/Store/Games")
        try FileManager.default.createDirectory(at: store, withIntermediateDirectories: true)
        try FileManager.default.setAttributes([.posixPermissions: 0o555], ofItemAtPath: store.path)
        let phone = TestDevice("Old", in: folder)
        let game = try XCTUnwrap(phone.library.games.first)
        XCTAssertNil(game.sha1, "tried again next launch")
        XCTAssertEqual(phone.library.romURL(for: game), root.appendingPathComponent("Documents/ROMs/Quest.gb"),
                       "still playable where it was")
        XCTAssertEqual(phone.save(of: game), [7])
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.appendingPathComponent("Documents/States/Quest/slot-1.ss").path))

        try FileManager.default.setAttributes([.posixPermissions: 0o755], ofItemAtPath: store.path)
        let again = TestDevice("Old", in: folder)
        XCTAssertNotNil(again.library.games.first?.sha1)
        XCTAssertEqual(again.save(of: again.library.games[0]), [7])
    }

    // MARK: Large files

    /// A 1 GB game goes to the cloud and back without being read into memory.
    func testLargeGameFilesStream() async throws {
        let source = folder.appendingPathComponent("big.gba")
        FileManager.default.createFile(atPath: source.path, contents: nil)
        let handle = try FileHandle(forWritingTo: source)
        try handle.truncate(atOffset: 1 << 30)
        try handle.seek(toOffset: 12345)
        handle.write(Data("PocketPlay".utf8))
        try handle.close()
        let sha1 = try FileHash.sha1(of: source)

        let sender = FakeLibrary(folder: folder.appendingPathComponent("Sender"))
        sender.add(SyncGame(sha1: sha1, title: "Big", platform: .gba, fileName: "big.gba", romURL: source,
                            saveURL: sender.folder.appendingPathComponent("big.sav"),
                            statesFolder: sender.folder.appendingPathComponent("states")))
        let receiver = FakeLibrary(folder: folder.appendingPathComponent("Receiver"))
        let before = Self.peakFootprint()
        for (library, name) in [(sender, "Sender"), (receiver, "Receiver")] {
            var engine = SyncEngine(cloud: cloud, library: library, storeURL: library.folder.appendingPathComponent("store.json"),
                                    backupsFolder: library.folder.appendingPathComponent("Backups"),
                                    deletions: PendingDeletions(url: library.folder.appendingPathComponent("d.json")),
                                    deviceName: name)
            engine.uploadROMs = true
            engine.downloadROMs = true
            engine.freeSpace = { 100 << 30 }
            _ = try await engine.run()
        }
        XCTAssertEqual(receiver.added.count, 1)
        XCTAssertEqual(try FileHash.sha1(of: receiver.added[0]), sha1)
        let growth = Self.peakFootprint() - before
        XCTAssertLessThan(growth, 200 << 20, "peak memory grew by \(growth >> 20) MB")
    }

    static func peakFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) { task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count) }
        }
        return result == KERN_SUCCESS ? info.ledger_phys_footprint_peak > 0 ? UInt64(info.ledger_phys_footprint_peak) : info.phys_footprint : 0
    }
}

/// A library for the engine alone: games given directly, games added recorded.
final class FakeLibrary: SyncLibrary {
    let folder: URL
    private var list: [SyncGame] = []
    var added: [URL] = []

    init(folder: URL) {
        self.folder = folder
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    func add(_ game: SyncGame) { list.append(game) }
    func games() async -> [SyncGame] { list }
    func isOpen(_ sha1: String) -> Bool { false }

    func addGame(sha1: String, from file: URL, metadata: [String: String]) async throws {
        let destination = folder.appendingPathComponent("\(sha1).rom")
        try FileManager.default.moveItem(at: file, to: destination)
        added.append(destination)
        list.append(SyncGame(sha1: sha1, title: metadata["title"] ?? "", platform: .gba, fileName: metadata["fileName"] ?? "",
                             romURL: destination, saveURL: folder.appendingPathComponent("\(sha1).sav"),
                             statesFolder: folder.appendingPathComponent(sha1)))
    }

    func updateGame(sha1: String, metadata: [String: String]) async {}
    func removeGame(sha1: String) async { list.removeAll { $0.sha1 == sha1 } }
}
