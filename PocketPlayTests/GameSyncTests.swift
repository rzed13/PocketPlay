// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// A games folder in a local directory, counting what moves.
private final class FolderGameProvider: GameFileProvider {
    let folder: URL
    var uploads: [String] = []
    var downloads: [String] = []
    private var generations: [String: Int] = [:]

    init(folder: URL) throws {
        self.folder = folder
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    private func remote(_ name: String) -> RemoteSave? {
        let url = folder.appendingPathComponent(name)
        guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
        return RemoteSave(name: name, modified: values.contentModificationDate ?? Date(), id: name,
                          revision: "\(name)#\(generations[name, default: 0])", size: Int64(values.fileSize ?? 0))
    }

    func listFiles() async throws -> [RemoteSave] {
        try FileManager.default.contentsOfDirectory(atPath: folder.path).compactMap(remote)
    }

    func remoteFile(at path: String) async throws -> RemoteSave? { remote(path) }

    func uploadFile(_ local: URL, as path: String, replacing existing: RemoteSave?,
                    progress: @escaping (Int64) -> Void) async throws -> RemoteSave {
        uploads.append(path)
        try replaceFile(at: folder.appendingPathComponent(path), with: local)
        generations[path, default: 0] += 1
        let stored = remote(path)!
        progress(stored.size ?? 0)
        return stored
    }

    func downloadFile(_ remote: RemoteSave, to local: URL, progress: @escaping (Int64) -> Void) async throws {
        downloads.append(remote.name)
        try replaceFile(at: local, with: folder.appendingPathComponent(remote.id))
        progress(remote.size ?? 0)
    }

    func deleteFile(_ remote: RemoteSave) async throws {
        try FileManager.default.removeItem(at: folder.appendingPathComponent(remote.id))
        generations[remote.name, default: 0] += 1
    }

    var index: CloudGameIndex? {
        (try? Data(contentsOf: folder.appendingPathComponent(CloudGameIndex.fileName))).flatMap(CloudGameIndex.decode)
    }

    /// Game files only.
    var gameFiles: [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [])
            .filter { $0 != CloudGameIndex.fileName }.sorted()
    }
}

/// Game files copied between one person's devices.
@MainActor
final class GameSyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderGameProvider!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        cloud = try FolderGameProvider(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// One device's library, with its own skip list.
    private func device(_ name: String) -> GameLibrary {
        let root = folder.appendingPathComponent(name)
        let defaults = UserDefaults(suiteName: "GameSyncTests-\(UUID().uuidString)")!
        return GameLibrary(root: root.appendingPathComponent("Library"), documents: root.appendingPathComponent("Documents"),
                           syncStateFolder: root.appendingPathComponent("Save Sync"), looksUpArtwork: false,
                           skipList: GameSkipList(defaults: defaults))
    }

    private func engine(_ library: GameLibrary, name: String = "Phone") -> GameSyncEngine {
        var engine = GameSyncEngine(catalog: LibraryGameCatalog(library: library), provider: cloud, deviceName: name)
        engine.scratchFolder = folder.appendingPathComponent("Scratch-\(name)")
        engine.skipList = library.skipList.entries
        engine.freeSpace = { 100 << 30 }
        return engine
    }

    /// A small Game Boy cartridge header; `title` makes each game's checksum different.
    private func addROM(_ fileName: String, title: String, to library: GameLibrary) throws {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])
        let name = Array(title.utf8.prefix(8))
        rom.replaceSubrange(0x134..<(0x134 + name.count), with: name)
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        try Data(rom).write(to: library.romsFolder.appendingPathComponent(fileName))
        library.scanForNewGames()
    }

    func testNewGameIsSent() async throws {
        let phone = device("Phone")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        let report = try await engine(phone).run()
        XCTAssertEqual(report.uploaded, ["Quest"])
        XCTAssertEqual(cloud.gameFiles, ["Quest.gb"])
        let entry = try XCTUnwrap(cloud.index?.games.first)
        let game = try XCTUnwrap(phone.games.first)
        XCTAssertEqual(entry.romChecksum, game.romChecksum)
        XCTAssertNotNil(game.romChecksum, "worked out and kept in the library")
        XCTAssertEqual(entry.title, "Quest")
        XCTAssertEqual(entry.platform, .gb)
        XCTAssertEqual(entry.size, 0x8000)
        XCTAssertEqual(entry.sha256, try SaveSyncEngine.sha256(of: phone.romURL(for: game)))
        XCTAssertEqual(entry.uploadedBy, "Phone")
        XCTAssertEqual(cloud.uploads.last, CloudGameIndex.fileName, "listed after the file is there")

        // Nothing new: nothing moves.
        cloud.uploads = []
        let again = try await engine(phone).run()
        XCTAssertTrue(again.uploaded.isEmpty && again.downloaded.isEmpty)
        XCTAssertTrue(cloud.uploads.isEmpty)
    }

    func testMissingGameIsDownloadedIntoTheLibrary() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        phone.rename(phone.games[0], to: "My Quest")
        _ = try await engine(phone).run()

        let report = try await engine(tablet, name: "Tablet").run()
        XCTAssertEqual(report.downloaded, ["My Quest"])
        let game = try XCTUnwrap(tablet.games.first)
        XCTAssertEqual(game.title, "My Quest")
        XCTAssertEqual(game.platform, .gb)
        XCTAssertEqual(game.romFileName, "Quest.gb", "same file name, so its saves line up by name")
        XCTAssertEqual(game.romChecksum, phone.games[0].romChecksum)
        XCTAssertEqual(try Data(contentsOf: tablet.romURL(for: game)), try Data(contentsOf: phone.romURL(for: phone.games[0])))
        XCTAssertTrue((try FileManager.default.contentsOfDirectory(atPath: folder.appendingPathComponent("Scratch-Tablet").path))
            .isEmpty, "no temporary files left")
    }

    func testSameGameUnderAnotherNameIsNotFetchedAgain() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        try addROM("Quest (Europe).gb", title: "QUEST", to: tablet)
        _ = try await engine(phone).run()
        cloud.uploads = []
        let report = try await engine(tablet, name: "Tablet").run()
        XCTAssertTrue(report.downloaded.isEmpty && report.uploaded.isEmpty)
        XCTAssertTrue(cloud.uploads.isEmpty && cloud.downloads.filter { $0 != CloudGameIndex.fileName }.isEmpty)
        XCTAssertEqual(tablet.games.count, 1)
    }

    func testDeletedGameIsNotDownloadedAgainUntilAskedFor() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        _ = try await engine(phone).run()
        _ = try await engine(tablet, name: "Tablet").run()
        let game = try XCTUnwrap(tablet.games.first)

        tablet.delete(game)
        let report = try await engine(tablet, name: "Tablet").run()
        XCTAssertTrue(report.downloaded.isEmpty)
        XCTAssertTrue(tablet.games.isEmpty)
        XCTAssertEqual(cloud.gameFiles, ["Quest.gb"], "still in the cloud")
        XCTAssertEqual(phone.games.count, 1, "and on the phone")

        // Asked for in Games in the Cloud.
        let entry = try XCTUnwrap(cloud.index?.games.first)
        tablet.skipList.remove(entry)
        let asked = try await engine(tablet, name: "Tablet").download(entry.romChecksum)
        XCTAssertEqual(asked.downloaded, ["Quest"])
        XCTAssertEqual(tablet.games.count, 1)
    }

    func testGameDeletedInTheFilesAppIsNotDownloadedAgain() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        _ = try await engine(phone).run()
        _ = try await engine(tablet, name: "Tablet").run()
        try FileManager.default.removeItem(at: tablet.romURL(for: tablet.games[0]))
        tablet.scanForNewGames()
        let report = try await engine(tablet, name: "Tablet").run()
        XCTAssertTrue(report.downloaded.isEmpty)
        XCTAssertTrue(tablet.games.isEmpty)
    }

    func testFileThatDoesNotMatchIsRejected() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        _ = try await engine(phone).run()
        try Data("damaged".utf8).write(to: cloud.folder.appendingPathComponent("Quest.gb"))

        let report = try await engine(tablet, name: "Tablet").run()
        XCTAssertTrue(report.downloaded.isEmpty)
        XCTAssertEqual(report.failed.map(\.0), ["Quest"])
        XCTAssertTrue(tablet.games.isEmpty)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: tablet.romsFolder.path), [])
        XCTAssertNotNil(report.summary)
    }

    func testOnMobileDataGameFilesWaitForWiFi() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        var phoneEngine = engine(phone)
        phoneEngine.transfersAllowed = false
        var report = try await phoneEngine.run()
        XCTAssertEqual(report.waitingForWiFi, ["Quest"])
        XCTAssertTrue(cloud.gameFiles.isEmpty && cloud.index == nil)

        _ = try await engine(phone).run()
        try addROM("Other.gb", title: "OTHER", to: tablet)
        var tabletEngine = engine(tablet, name: "Tablet")
        tabletEngine.transfersAllowed = false
        report = try await tabletEngine.run()
        XCTAssertEqual(Set(report.waitingForWiFi), ["Quest", "Other"])
        XCTAssertEqual(tablet.games.count, 1)
        XCTAssertEqual(cloud.gameFiles, ["Quest.gb"])
    }

    func testDownloadThatWouldFillTheDeviceIsLeft() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        _ = try await engine(phone).run()
        var tabletEngine = engine(tablet, name: "Tablet")
        tabletEngine.freeSpace = { (1 << 30) + 1000 }
        let report = try await tabletEngine.run()
        XCTAssertEqual(report.noSpace, ["Quest"])
        XCTAssertTrue(tablet.games.isEmpty)
    }

    func testGameRemovedFromTheCloudIsNotSentBack() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        _ = try await engine(phone).run()
        _ = try await engine(tablet, name: "Tablet").run()
        let checksum = try XCTUnwrap(phone.games.first?.romChecksum)

        try await engine(tablet, name: "Tablet").remove(checksum)
        XCTAssertEqual(cloud.gameFiles, [])
        XCTAssertNotNil(cloud.index?.entry(checksum)?.removedAt)
        _ = try await engine(phone).run()
        _ = try await engine(tablet, name: "Tablet").run()
        XCTAssertEqual(cloud.gameFiles, [], "devices that have it don't send it back")
        XCTAssertEqual(phone.games.count, 1)
        XCTAssertEqual(tablet.games.count, 1)

        try await engine(phone).allowAgain(checksum)
        _ = try await engine(phone).run()
        XCTAssertEqual(cloud.gameFiles, ["Quest.gb"])
    }

    func testDifferentGamesWithTheSameFileNameBothFit() async throws {
        let phone = device("Phone"), tablet = device("Tablet")
        try addROM("Quest.gb", title: "QUEST", to: phone)
        try addROM("Quest.gb", title: "OTHER", to: tablet)
        _ = try await engine(phone).run()
        _ = try await engine(tablet, name: "Tablet").run()
        XCTAssertEqual(cloud.gameFiles, ["Quest (2).gb", "Quest.gb"])
        _ = try await engine(phone).run()
        XCTAssertEqual(phone.games.map(\.romFileName).sorted(), ["Quest (2).gb", "Quest.gb"])
    }

    // MARK: Large files

    /// A 1 GB game goes up and down without being read into memory.
    func testLargeGameIsStreamed() async throws {
        let rom = folder.appendingPathComponent("Big.3ds")
        FileManager.default.createFile(atPath: rom.path, contents: Data("NCSD".utf8))
        let handle = try FileHandle(forWritingTo: rom)
        try handle.truncate(atOffset: 1 << 30)    // sparse: takes no disk space
        try handle.close()

        let local = LocalGame(id: UUID(), title: "Big", platform: .n3ds, romFileName: "Big.3ds", url: rom, romChecksum: "0b16b16b")
        let sender = FakeCatalog(games: [local]), receiver = FakeCatalog(games: [])
        let before = Self.peakFootprint()
        XCTAssertGreaterThan(before, 0, "the footprint can be read")
        var up = GameSyncEngine(catalog: sender, provider: cloud, deviceName: "Phone")
        up.scratchFolder = folder.appendingPathComponent("Scratch")
        _ = try await up.run()
        var down = GameSyncEngine(catalog: receiver, provider: cloud, deviceName: "Tablet")
        down.scratchFolder = folder.appendingPathComponent("Scratch")
        down.freeSpace = { 100 << 30 }
        let report = try await down.run()
        XCTAssertEqual(report.downloaded, ["Big"])
        XCTAssertEqual(receiver.added.first?.size, 1 << 30)
        let growth = Int64(Self.peakFootprint()) - Int64(before)
        XCTAssertLessThan(growth, 200 << 20, "peak memory grew by \(growth >> 20) MB")
    }

    /// The engine never reads a game file into memory; the only file it reads whole is games.json.
    func testEngineReadsNoGameFileWhole() throws {
        let source = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("PocketPlay/Sync/GameSyncEngine.swift")
        let lines = try String(contentsOf: source).components(separatedBy: "\n").filter { $0.contains("Data(contentsOf:") }
        XCTAssertEqual(lines.count, 1)
        XCTAssertTrue(lines.first?.contains("CloudGameIndex.decode") == true)
    }

    private static func peakFootprint() -> UInt64 {
        var info = task_vm_info_data_t()
        var count = mach_msg_type_number_t(MemoryLayout<task_vm_info_data_t>.size / MemoryLayout<integer_t>.size)
        let result = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(TASK_VM_INFO), $0, &count)
            }
        }
        return result == KERN_SUCCESS ? UInt64(max(info.ledger_phys_footprint_peak, 0)) : 0
    }
}

/// A library that only records what it's given.
private final class FakeCatalog: GameSyncCatalog {
    var games: [LocalGame]
    var added: [CloudGame] = []
    init(games: [LocalGame]) { self.games = games }
    func localGames() async -> [LocalGame] { games }
    func setChecksum(_ checksum: String, for game: UUID) async {}
    func addGame(from file: URL, as entry: CloudGame) async throws {
        added.append(entry)
        try FileManager.default.removeItem(at: file)
    }
}
