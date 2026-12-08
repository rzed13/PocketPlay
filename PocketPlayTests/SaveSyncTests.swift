// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import XCTest
@testable import PocketPlay

/// A sync service kept in memory.
private final class MemoryProvider: SaveSyncProvider {
    var displayName: String { "Memory" }
    var files: [String: (data: Data, modified: Date)] = [:]
    var uploads: [String] = []

    func listSaves() async throws -> [RemoteSave] {
        files.map { RemoteSave(name: $0.key, modified: $0.value.modified, id: $0.key,
                               revision: "\($0.value.data.hashValue)", size: Int64($0.value.data.count)) }
    }

    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
        let data = try Data(contentsOf: local)
        files[path] = (data, modified)
        uploads.append(path)
        return RemoteSave(name: path, modified: modified, id: path, revision: "\(data.hashValue)", size: Int64(data.count))
    }

    func download(_ remote: RemoteSave, to local: URL) async throws {
        guard let file = files[remote.id] else { throw SyncError.server("missing \(remote.id)") }
        try file.data.write(to: local)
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

    func engine(_ provider: SaveSyncProvider, legacy: URL? = nil) -> SaveSyncEngine {
        var engine = SaveSyncEngine(catalog: LibraryCatalog(savesFolder: saves, stateFolders: [SaveSyncTests.game: states]),
                                    backupsFolder: backups, stateURL: stateURL, provider: provider, deviceName: name)
        engine.legacyStateURL = legacy
        return engine
    }

    var save: URL { saves.appendingPathComponent(SaveSyncTests.game + ".sav") }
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
}
