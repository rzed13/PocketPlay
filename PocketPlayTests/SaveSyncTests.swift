// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import XCTest
@testable import PocketPlay

/// A sync service kept in memory.
private final class MemoryProvider: SaveSyncProvider {
    var displayName: String { "Memory" }
    var files: [String: (data: Data, modified: Date)] = [:]
    var uploads: [String] = []
    /// Paths downloaded, in order.
    var downloads: [String] = []
    /// Called with each upload's path before it's stored, and after.
    var beforeUpload: ((String) -> Void)?
    var afterUpload: ((String) -> Void)?

    /// Changes exactly when the content does, like Drive's MD5.
    private static func revision(_ data: Data) -> String {
        SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
    }

    private func remote(_ path: String) -> RemoteSave? {
        files[path].map { RemoteSave(name: path, modified: $0.modified, id: path,
                                     revision: Self.revision($0.data), size: Int64($0.data.count)) }
    }

    func listSaves() async throws -> [RemoteSave] {
        files.keys.compactMap(remote)
    }

    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
        beforeUpload?(path)
        let data = try Data(contentsOf: local)
        files[path] = (data, modified)
        uploads.append(path)
        let stored = remote(path)!
        afterUpload?(path)
        return stored
    }

    func download(_ remote: RemoteSave, to local: URL) async throws {
        guard let file = files[remote.id] else { throw SyncError.server("missing \(remote.id)") }
        downloads.append(remote.id)
        try file.data.write(to: local)
    }

    func remoteFile(at path: String) async throws -> RemoteSave? { remote(path) }

    /// Writes a manifest as another device would.
    func writeManifest(_ manifest: RecordManifest, for game: String) {
        files["\(game)/manifest.json"] = (try! manifest.encoded(), Date())
    }

    func manifest(_ game: String) -> RecordManifest? {
        files["\(game)/manifest.json"].flatMap { RecordManifest.decode($0.data) }
    }
}

/// One device: its saves folder, a states folder for the game, and its sync state.
private struct Device {
    let root: URL
    let name: String
    var saves: URL { root.appendingPathComponent("Saves") }
    var states: URL { root.appendingPathComponent("States") }
    var backups: URL { saves.appendingPathComponent("Sync Backups") }
    var stateURL: URL { root.appendingPathComponent("sync-v3.json") }

    init(_ name: String, in folder: URL) throws {
        self.name = name
        root = folder.appendingPathComponent(name)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("Saves"), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("States"), withIntermediateDirectories: true)
    }

    /// The device holds one game, by default named `SaveSyncTests.game`, made from a game file with `checksum`.
    func engine(_ provider: SaveSyncProvider, legacy: URL? = nil, game: String = SaveSyncTests.game,
                checksum: String? = nil) -> SaveSyncEngine {
        let catalog = LibraryCatalog(savesFolder: saves, stateFolders: [game: states],
                                     checksums: checksum.map { [game: $0] } ?? [:])
        var engine = SaveSyncEngine(catalog: catalog, backupsFolder: backups, stateURL: stateURL,
                                    provider: provider, deviceName: name)
        engine.legacyStateURL = legacy
        return engine
    }

    var save: URL { saves.appendingPathComponent(SaveSyncTests.game + ".sav") }
    func save(named game: String) -> URL { saves.appendingPathComponent(game + ".sav") }
    var syncState: SyncState { SyncState.load(from: stateURL) }
    func state(_ slot: Int, _ ext: String = "ss") -> URL { states.appendingPathComponent("slot-\(slot).\(ext)") }

    func write(_ text: String, to url: URL, at date: Date = Date()) throws {
        try Data(text.utf8).write(to: url)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
    }

    func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    /// Every file under the backups folder, by name.
    func backupNames() -> [String] {
        let all = FileManager.default.enumerator(at: backups, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        return all.filter { !$0.hasDirectoryPath }.map(\.lastPathComponent).sorted()
    }
}

final class SaveSyncTests: XCTestCase {
    static let game = "Test Quest"
    private var folder: URL!
    private var cloud: MemoryProvider!
    private var phone: Device!
    private var tablet: Device!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        cloud = MemoryProvider()
        phone = try Device("Phone", in: folder)
        tablet = try Device("Tablet", in: folder)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// Save, resume point (slot 0) with its thumbnail, and slot 2 on the phone.
    private func playOnPhone(_ tag: String) throws {
        try phone.write("save \(tag)", to: phone.save)
        try phone.write("resume \(tag)", to: phone.state(0))
        try phone.write("resume png \(tag)", to: phone.state(0, "png"))
        try phone.write("slot2 \(tag)", to: phone.state(2))
    }

    /// Replacing goes through a temporary file renamed over the old one.
    func testReplaceFileIsAtomicAndCreatesFolders() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let source = folder.appendingPathComponent("new.sav")
        let destination = folder.appendingPathComponent("Game/Game.sav")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("new".utf8).write(to: source)
        try replaceFile(at: destination, with: source)          // folder made as needed
        XCTAssertEqual(try Data(contentsOf: destination), Data("new".utf8))
        try Data("newer".utf8).write(to: source)
        try replaceFile(at: destination, with: source)          // over an existing file
        XCTAssertEqual(try Data(contentsOf: destination), Data("newer".utf8))
        XCTAssertEqual(try Data(contentsOf: source), Data("newer".utf8), "the source is copied, not moved")
        let left = try FileManager.default.contentsOfDirectory(atPath: destination.deletingLastPathComponent().path)
        XCTAssertEqual(left, ["Game.sav"], "no temporary files left")
    }

    /// Google's answer must carry the same state value the sign-in sent.
    func testGoogleSignInChecksState() throws {
        let good = URL(string: "com.example:/oauth2redirect?state=abc&code=xyz")!
        XCTAssertEqual(try GoogleDriveProvider.signInCode(from: good, state: "abc"), "xyz")
        XCTAssertThrowsError(try GoogleDriveProvider.signInCode(from: good, state: "other"))
        let noState = URL(string: "com.example:/oauth2redirect?code=xyz")!
        XCTAssertThrowsError(try GoogleDriveProvider.signInCode(from: noState, state: "abc"))
        let noCode = URL(string: "com.example:/oauth2redirect?state=abc")!
        XCTAssertThrowsError(try GoogleDriveProvider.signInCode(from: noCode, state: "abc"))
    }

    func testCatalogMapsResumePointAndSlots() {
        let catalog = LibraryCatalog(savesFolder: phone.saves, stateFolders: [Self.game: phone.states])
        XCTAssertEqual(catalog.localURL(of: "States/resume.ss", in: Self.game), phone.state(0))
        XCTAssertEqual(catalog.localURL(of: "States/slot-3.json", in: Self.game), phone.state(3, "json"))
        XCTAssertEqual(catalog.localURL(of: "\(Self.game).sav", in: Self.game), phone.save)
        XCTAssertNil(catalog.localURL(of: "States/slot-0.ss", in: Self.game))
        XCTAssertNil(catalog.localURL(of: "States/slot-9.ss", in: Self.game))
        XCTAssertNil(catalog.localURL(of: "manifest.json", in: Self.game))
    }

    func testChangeOnOneDeviceMovesTheWholeRecord() async throws {
        try playOnPhone("1")
        var report = try await phone.engine(cloud).run()
        XCTAssertEqual(report.uploaded, [Self.game])
        let manifest = try XCTUnwrap(cloud.manifest(Self.game))
        XCTAssertEqual(manifest.version, 1)
        XCTAssertEqual(manifest.device, "Phone")
        XCTAssertEqual(Set(manifest.files.keys),
                       ["\(Self.game).sav", "States/resume.ss", "States/resume.png", "States/slot-2.ss"])
        XCTAssertEqual(cloud.uploads.last, "\(Self.game)/manifest.json", "manifest goes last")

        // The tablet has nothing yet: it takes the record whole.
        report = try await tablet.engine(cloud).run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertEqual(tablet.read(tablet.save), "save 1")
        XCTAssertEqual(tablet.read(tablet.state(0)), "resume 1")
        XCTAssertEqual(tablet.read(tablet.state(0, "png")), "resume png 1")
        XCTAssertEqual(tablet.read(tablet.state(2)), "slot2 1")

        // Nothing changed: nothing moves.
        cloud.uploads = []
        report = try await phone.engine(cloud).run()
        XCTAssertTrue(report.uploaded.isEmpty && report.downloaded.isEmpty && report.conflicts.isEmpty)
        XCTAssertTrue(cloud.uploads.isEmpty)
    }

    func testCloudChangeReplacesLocalRecordAndBacksItUp() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()

        // Played on the tablet: new save and resume point, slot 2 deleted.
        try tablet.write("save 2", to: tablet.save, at: Date().addingTimeInterval(60))
        try tablet.write("resume 2", to: tablet.state(0), at: Date().addingTimeInterval(60))
        try FileManager.default.removeItem(at: tablet.state(2))
        var report = try await tablet.engine(cloud).run()
        XCTAssertEqual(report.uploaded, [Self.game])
        XCTAssertEqual(cloud.manifest(Self.game)?.version, 2)

        report = try await phone.engine(cloud).run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertEqual(phone.read(phone.save), "save 2")
        XCTAssertEqual(phone.read(phone.state(0)), "resume 2")
        XCTAssertFalse(FileManager.default.fileExists(atPath: phone.state(2).path), "record replaced whole")
        XCTAssertTrue(phone.backupNames().contains("iPhone - \(Self.game).sav"))
        XCTAssertTrue(phone.backupNames().contains("iPhone - slot-2.ss"))
    }

    func testOpenGameIsNotReplaced() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        try tablet.write("save 2", to: tablet.save, at: Date().addingTimeInterval(60))
        _ = try await tablet.engine(cloud).run()

        OpenGames.shared.insert(saveURL: phone.save)
        defer { OpenGames.shared.remove(saveURL: phone.save) }
        let report = try await phone.engine(cloud).run()
        XCTAssertEqual(report.skipped, [Self.game])
        XCTAssertEqual(phone.read(phone.save), "save 1")
    }

    private func makeConflict() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        try tablet.write("save tablet", to: tablet.save, at: Date().addingTimeInterval(120))
        _ = try await tablet.engine(cloud).run()
        try phone.write("save phone", to: phone.save, at: Date().addingTimeInterval(60))
        try phone.write("resume phone", to: phone.state(0), at: Date().addingTimeInterval(60))
    }

    func testBothChangedIsAConflictAndNothingIsTouched() async throws {
        try await makeConflict()
        let uploads = cloud.uploads.count
        let report = try await phone.engine(cloud).run()
        let conflict = try XCTUnwrap(report.conflicts.first)
        XCTAssertEqual(conflict.game, Self.game)
        XCTAssertEqual(conflict.cloudDevice, "Tablet")
        XCTAssertEqual(conflict.cloudVersion, 2)
        XCTAssertEqual(phone.read(phone.save), "save phone")
        XCTAssertEqual(cloud.uploads.count, uploads)
        XCTAssertEqual(phone.engine(cloud).conflicts().map(\.game), [Self.game], "remembered between runs")

        // Still conflicted next time.
        let again = try await phone.engine(cloud).run()
        XCTAssertEqual(again.conflicts.count, 1)
    }

    func testResolveKeepingThisDevice() async throws {
        try await makeConflict()
        _ = try await phone.engine(cloud).run()
        try await phone.engine(cloud).resolve(Self.game, keeping: .keepLocal)

        XCTAssertTrue(phone.engine(cloud).conflicts().isEmpty)
        let manifest = try XCTUnwrap(cloud.manifest(Self.game))
        XCTAssertEqual(manifest.version, 3)
        XCTAssertEqual(manifest.device, "Phone")
        XCTAssertEqual(String(decoding: try XCTUnwrap(cloud.files["\(Self.game)/\(Self.game).sav"]).data, as: UTF8.self), "save phone")
        XCTAssertTrue(phone.backupNames().contains("Cloud - \(Self.game).sav"))

        // The tablet takes the kept copy.
        _ = try await tablet.engine(cloud).run()
        XCTAssertEqual(tablet.read(tablet.save), "save phone")
        XCTAssertEqual(tablet.read(tablet.state(0)), "resume phone")
    }

    func testResolveKeepingOtherDevice() async throws {
        try await makeConflict()
        _ = try await phone.engine(cloud).run()
        try await phone.engine(cloud).resolve(Self.game, keeping: .keepCloud)

        XCTAssertTrue(phone.engine(cloud).conflicts().isEmpty)
        XCTAssertEqual(phone.read(phone.save), "save tablet")
        XCTAssertEqual(phone.read(phone.state(0)), "resume 1", "resume point comes with the tablet's record")
        XCTAssertTrue(phone.backupNames().contains("iPhone - \(Self.game).sav"))
        XCTAssertTrue(phone.backupNames().contains("iPhone - resume.ss"))

        // Agreed now: the next sync does nothing.
        let report = try await phone.engine(cloud).run()
        XCTAssertTrue(report.uploaded.isEmpty && report.downloaded.isEmpty && report.conflicts.isEmpty)
    }

    /// Files synced one by one before records existed, with no manifest in the cloud.
    private func legacySetup() throws -> URL {
        try phone.write("save 1", to: phone.save)
        try phone.write("slot2 1", to: phone.state(2))
        for (path, text) in ["\(Self.game).sav": "save 1", "States/slot-2.ss": "slot2 1"] {
            cloud.files["\(Self.game)/\(path)"] = (Data(text.utf8), Date())
        }
        let baselines: [String: Any] = [
            "\(Self.game)/\(Self.game).sav": ["hash": try SaveSyncEngine.sha256(of: phone.save)],
            "\(Self.game)/States/slot-2.ss": ["hash": try SaveSyncEngine.sha256(of: phone.state(2))],
        ]
        let legacy = folder.appendingPathComponent("v2.json")
        try JSONSerialization.data(withJSONObject: ["baselines": baselines, "deferred": [:]]).write(to: legacy)
        return legacy
    }

    func testMigrationFromPerFileSync() async throws {
        let legacy = try legacySetup()
        // The resume point never synced before; it's new here, not a conflict.
        try phone.write("resume 1", to: phone.state(0))
        let report = try await phone.engine(cloud, legacy: legacy).run()
        XCTAssertTrue(report.conflicts.isEmpty)
        XCTAssertEqual(report.uploaded, [Self.game])
        let manifest = try XCTUnwrap(cloud.manifest(Self.game))
        XCTAssertEqual(manifest.version, 1)
        XCTAssertNotNil(manifest.files["States/resume.ss"])
    }

    func testMigrationTakesNewerLegacyCloudSave() async throws {
        let legacy = try legacySetup()
        // Another device sent a newer save under per-file sync.
        cloud.files["\(Self.game)/\(Self.game).sav"] = (Data("save other".utf8), Date())
        let report = try await phone.engine(cloud, legacy: legacy).run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertEqual(phone.read(phone.save), "save other")
        XCTAssertTrue(phone.backupNames().contains("iPhone - \(Self.game).sav"))
    }

    func testMigrationWithBothChangedIsAConflict() async throws {
        let legacy = try legacySetup()
        cloud.files["\(Self.game)/\(Self.game).sav"] = (Data("save other".utf8), Date())
        try phone.write("save mine", to: phone.save)
        let report = try await phone.engine(cloud, legacy: legacy).run()
        XCTAssertEqual(report.conflicts.map(\.game), [Self.game])
        XCTAssertEqual(phone.read(phone.save), "save mine")
    }

    // MARK: A game deleted and added back (review fix 1)

    /// Deleting a game keeps its battery save but not its states. Added back, it
    /// must take the cloud's states rather than send a record without them.
    func testReAddedGameTakesTheCloudRecordBack() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        XCTAssertNotNil(tablet.syncState.records[Self.game])

        // Deleted on the tablet: states go, the save stays, and the library tells sync to forget the game.
        try FileManager.default.removeItem(at: tablet.states)
        try FileManager.default.createDirectory(at: tablet.states, withIntermediateDirectories: true)
        SyncState.forget(games: [Self.game], inStateFilesIn: tablet.root)
        XCTAssertNil(tablet.syncState.records[Self.game])

        cloud.uploads = []
        let report = try await tablet.engine(cloud).run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertTrue(report.conflicts.isEmpty)
        XCTAssertTrue(cloud.uploads.isEmpty, "nothing sent")
        XCTAssertEqual(tablet.read(tablet.state(0)), "resume 1")
        XCTAssertEqual(tablet.read(tablet.state(2)), "slot2 1")
        let manifest = try XCTUnwrap(cloud.manifest(Self.game))
        XCTAssertEqual(manifest.version, 1)
        XCTAssertNotNil(manifest.files["States/slot-2.ss"], "the cloud keeps the states")

        // The phone keeps its states too.
        _ = try await phone.engine(cloud).run()
        XCTAssertEqual(phone.read(phone.state(2)), "slot2 1")
    }

    /// With nothing agreed, a device holding only part of the cloud's record takes the rest.
    func testDeviceHoldingPartOfTheRecordTakesTheRest() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        try tablet.write("save 1", to: tablet.save)
        let report = try await tablet.engine(cloud).run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertEqual(tablet.read(tablet.state(0)), "resume 1")
    }

    // MARK: Two devices writing at once (review fix 2)

    func testSendLeavesAManifestWrittenMeanwhileAlone() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        try phone.write("save phone", to: phone.save, at: Date().addingTimeInterval(60))

        // The tablet sends version 2 while the phone is part-way through sending.
        let tablets = RecordManifest(version: 2, device: "Tablet", savedAt: Date(),
                                     files: ["\(Self.game).sav": "elsewhere"])
        cloud.beforeUpload = { [cloud = cloud!] _ in
            cloud.writeManifest(tablets, for: Self.game)
            cloud.beforeUpload = nil
        }
        let report = try await phone.engine(cloud).run()
        XCTAssertTrue(report.uploaded.isEmpty)
        XCTAssertEqual(cloud.manifest(Self.game)?.device, "Tablet", "the other device's record isn't written over")
        XCTAssertEqual(cloud.manifest(Self.game)?.files, tablets.files)
        XCTAssertEqual(phone.syncState.records[Self.game]?.version, 1, "nothing new agreed")

        // Next time the phone sees both changed and asks.
        let again = try await phone.engine(cloud).run()
        XCTAssertEqual(again.conflicts.map(\.cloudVersion), [2])
    }

    func testManifestReplacedAsItIsWrittenIsLookedAtAgain() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        try phone.write("save phone", to: phone.save, at: Date().addingTimeInterval(60))

        // The tablet's version 2 lands just after the phone's.
        let tablets = RecordManifest(version: 2, device: "Tablet", savedAt: Date(),
                                     files: ["\(Self.game).sav": "elsewhere"])
        cloud.afterUpload = { [cloud = cloud!] path in
            guard path.hasSuffix("manifest.json") else { return }
            cloud.writeManifest(tablets, for: Self.game)
            cloud.afterUpload = nil
        }
        _ = try await phone.engine(cloud).run()
        XCTAssertNil(phone.syncState.records[Self.game], "what was agreed is forgotten")

        let again = try await phone.engine(cloud).run()
        XCTAssertEqual(again.conflicts.map(\.cloudDevice), ["Tablet"])
        XCTAssertEqual(phone.read(phone.save), "save phone")
    }

    // MARK: Accounts (review fix 3)

    func testEachAccountHasItsOwnSyncState() throws {
        let files = SyncStateFiles(folder: folder.appendingPathComponent("Save Sync"))
        var old = SyncState()
        old.records[Self.game] = RecordBaseline(version: 4, files: ["a": "b"])
        try old.save(to: files.url(service: "googleDrive", account: nil))

        let first = SyncStateFiles.accountKey("first@example.com")
        let second = SyncStateFiles.accountKey("second@example.com")
        XCTAssertNotEqual(first, second)
        XCTAssertFalse(first.contains("@"))

        // The account signed in when this build first runs takes the old file.
        files.adoptUnkeyedFiles(service: "googleDrive", account: first)
        XCTAssertEqual(SyncState.load(from: files.url(service: "googleDrive", account: first)).records[Self.game]?.version, 4)
        // Another account starts from nothing.
        files.adoptUnkeyedFiles(service: "googleDrive", account: second)
        XCTAssertTrue(SyncState.load(from: files.url(service: "googleDrive", account: second)).records.isEmpty)
        XCTAssertNotEqual(files.url(service: "googleDrive", account: first), files.url(service: "iCloud", account: first))
    }

    func testOldStateFilesStillLoad() throws {
        let url = folder.appendingPathComponent("old-v3.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data(#"{"records":{"Test Quest":{"version":2,"files":{"x":"y"}}},"conflicts":{},"hashCache":{}}"#.utf8).write(to: url)
        let state = SyncState.load(from: url)
        XCTAssertEqual(state.records[Self.game]?.version, 2)
        XCTAssertTrue(state.aliases.isEmpty && state.manifests.isEmpty)
    }

    // MARK: Matching games by their file's checksum (review fix 4)

    func testSameGameUnderAnotherNameSharesItsRecord() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud, checksum: "0000c0de").run()
        XCTAssertEqual(cloud.manifest(Self.game)?.romChecksum, "0000c0de")

        // The tablet's copy of the game file has another name.
        let other = "Test Quest (Europe)"
        let report = try await tablet.engine(cloud, game: other, checksum: "0000c0de").run()
        XCTAssertEqual(report.downloaded, [other])
        XCTAssertEqual(tablet.read(tablet.save(named: other)), "save 1")
        XCTAssertEqual(tablet.read(tablet.state(2)), "slot2 1")
        XCTAssertEqual(tablet.syncState.aliases[other], Self.game, "remembered")
        XCTAssertFalse(cloud.files.keys.contains { $0.hasPrefix(other) }, "no folder of its own")

        // Played on the tablet: its save goes into the shared record, under the record's name.
        try tablet.write("save 2", to: tablet.save(named: other), at: Date().addingTimeInterval(60))
        _ = try await tablet.engine(cloud, game: other, checksum: "0000c0de").run()
        XCTAssertEqual(cloud.manifest(Self.game)?.version, 2)
        XCTAssertNotNil(cloud.manifest(Self.game)?.files["\(Self.game).sav"])
        _ = try await phone.engine(cloud, checksum: "0000c0de").run()
        XCTAssertEqual(phone.read(phone.save), "save 2")
    }

    func testDifferentGameWithTheSameNameGetsItsOwnFolder() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud, checksum: "0000c0de").run()

        try tablet.write("save other game", to: tablet.save)
        let report = try await tablet.engine(cloud, checksum: "0badf00d").run()
        XCTAssertEqual(report.uploaded, [Self.game])
        XCTAssertTrue(report.downloaded.isEmpty && report.conflicts.isEmpty)
        let own = "\(Self.game) [0badf00d]"
        XCTAssertEqual(cloud.manifest(own)?.romChecksum, "0badf00d")
        XCTAssertEqual(cloud.files["\(own)/\(own).sav"].map { String(decoding: $0.data, as: UTF8.self) }, "save other game")
        XCTAssertEqual(cloud.manifest(Self.game)?.device, "Phone", "the other game's record is untouched")
        XCTAssertEqual(tablet.read(tablet.save), "save other game")

        // Neither device's saves cross over on later syncs.
        _ = try await phone.engine(cloud, checksum: "0000c0de").run()
        _ = try await tablet.engine(cloud, checksum: "0badf00d").run()
        XCTAssertEqual(phone.read(phone.save), "save 1")
        XCTAssertEqual(tablet.read(tablet.save), "save other game")
    }

    func testRecordsWithoutAChecksumMatchByName() async throws {
        // Sent by a build from before checksums.
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        XCTAssertNil(cloud.manifest(Self.game)?.romChecksum)

        let report = try await tablet.engine(cloud, checksum: "0badf00d").run()
        XCTAssertEqual(report.downloaded, [Self.game])
        XCTAssertEqual(tablet.read(tablet.save), "save 1")

        // A manifest written before the field existed still reads.
        let old = #"{"device":"Phone","files":{"a.sav":"1"},"savedAt":"2026-01-01T00:00:00Z","version":3}"#
        let manifest = try XCTUnwrap(RecordManifest.decode(Data(old.utf8)))
        XCTAssertEqual(manifest.version, 3)
        XCTAssertNil(manifest.romChecksum)
    }

    // MARK: Manifests read only when they change (review fix 5)

    func testSyncWithNothingChangedDownloadsNoManifests() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()

        cloud.downloads = []
        _ = try await phone.engine(cloud).run()
        _ = try await tablet.engine(cloud).run()
        XCTAssertEqual(cloud.downloads.filter { $0.hasSuffix("manifest.json") }, [])

        // A changed manifest is read again.
        try tablet.write("save 2", to: tablet.save, at: Date().addingTimeInterval(60))
        _ = try await tablet.engine(cloud).run()
        cloud.downloads = []
        _ = try await phone.engine(cloud).run()
        XCTAssertEqual(cloud.downloads.filter { $0.hasSuffix("manifest.json") }, ["\(Self.game)/manifest.json"])
        XCTAssertEqual(phone.read(phone.save), "save 2")
    }

    // MARK: Hashes

    func testHashingInChunksMatchesHashingAtOnce() throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let url = folder.appendingPathComponent("big.bin")
        let data = Data((0..<(3 << 20) + 12345).map { UInt8(truncatingIfNeeded: $0 &* 31) })
        try data.write(to: url)
        let expected = SHA256.hash(data: data).map { String(format: "%02x", $0) }.joined()
        XCTAssertEqual(try SaveSyncEngine.sha256(of: url), expected)
    }

    func testHashesOfDeletedFilesAreForgotten() async throws {
        try playOnPhone("1")
        _ = try await phone.engine(cloud).run()
        XCTAssertNotNil(phone.syncState.hashCache[phone.state(2).path])
        try FileManager.default.removeItem(at: phone.state(2))
        _ = try await phone.engine(cloud).run()
        XCTAssertNil(phone.syncState.hashCache[phone.state(2).path])
        XCTAssertNotNil(phone.syncState.hashCache[phone.save.path])
    }
}
