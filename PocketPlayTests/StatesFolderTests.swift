// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Save states live in the Files app (Documents/States/<Game>/); earlier builds
/// kept them privately by game ID, and they're moved on launch.
@MainActor
final class StatesFolderTests: XCTestCase {
    private var folder: URL!
    private var root: URL { folder.appendingPathComponent("Library") }
    private var documents: URL { folder.appendingPathComponent("Documents") }
    private let id = UUID()

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: documents.appendingPathComponent("ROMs"), withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A library from an earlier build: one game, "Quest.gb", with states under its ID.
    private func earlierBuild(states: [String: String]) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])
        rom.replaceSubrange(0x134..<0x13C, with: Array("PPTEST".utf8) + [0, 0])
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        try Data(rom).write(to: documents.appendingPathComponent("ROMs/Quest.gb"))
        let game = Game(id: id, title: "Quest", platform: .gb, romFileName: "Quest.gb", dateAdded: Date(), lastPlayed: nil)
        try JSONEncoder().encode([game]).write(to: root.appendingPathComponent("library.json"))
        let old = root.appendingPathComponent("States/\(id.uuidString)")
        try FileManager.default.createDirectory(at: old, withIntermediateDirectories: true)
        for (name, text) in states { try Data(text.utf8).write(to: old.appendingPathComponent(name)) }
        return old
    }

    private func makeLibrary() -> GameLibrary {
        GameLibrary(root: root, documents: documents, syncStateFolder: folder.appendingPathComponent("Save Sync"),
                    looksUpArtwork: false)
    }

    private func read(_ url: URL) -> String? { (try? Data(contentsOf: url)).map { String(decoding: $0, as: UTF8.self) } }

    func testStatesMoveToTheFilesApp() throws {
        let old = try earlierBuild(states: ["slot-0.ss": "resume", "slot-0.png": "thumb", "slot-3.ss": "three", "slot-3.json": "{}"])
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: old.appendingPathComponent("slot-3.ss").path)
        let library = makeLibrary()
        let game = try XCTUnwrap(library.games.first)
        let states = library.statesFolderURL(for: game)
        XCTAssertEqual(states, documents.appendingPathComponent("States/Quest", isDirectory: true))
        XCTAssertEqual(read(states.appendingPathComponent("slot-0.ss")), "resume")
        XCTAssertEqual(read(states.appendingPathComponent("slot-3.ss")), "three")
        XCTAssertEqual(read(states.appendingPathComponent("slot-3.json")), "{}")
        XCTAssertEqual(SaveSyncEngine.modified(states.appendingPathComponent("slot-3.ss")), date, "dates kept")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: library.legacyStatesFolder.path), "empty old folder removed")
    }

    func testExistingFilesAreMergedNotOverwritten() throws {
        let old = try earlierBuild(states: ["slot-1.ss": "old one", "slot-2.ss": "old two", "slot-4.ss": "same"])
        let destination = documents.appendingPathComponent("States/Quest")
        try FileManager.default.createDirectory(at: destination, withIntermediateDirectories: true)
        // slot-1 here is newer: kept. slot-2 here is older: replaced. slot-4 is the same.
        try Data("new one".utf8).write(to: destination.appendingPathComponent("slot-1.ss"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-3600)],
                                              ofItemAtPath: old.appendingPathComponent("slot-1.ss").path)
        try Data("older two".utf8).write(to: destination.appendingPathComponent("slot-2.ss"))
        try FileManager.default.setAttributes([.modificationDate: Date().addingTimeInterval(-7200)],
                                              ofItemAtPath: destination.appendingPathComponent("slot-2.ss").path)
        try Data("same".utf8).write(to: destination.appendingPathComponent("slot-4.ss"))

        _ = makeLibrary()
        XCTAssertEqual(read(destination.appendingPathComponent("slot-1.ss")), "new one")
        XCTAssertEqual(read(destination.appendingPathComponent("slot-2.ss")), "old two")
        XCTAssertEqual(read(destination.appendingPathComponent("slot-4.ss")), "same")
        // The older, different copy isn't thrown away.
        XCTAssertEqual(read(old.appendingPathComponent("slot-1.ss")), "old one")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("slot-2.ss").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.appendingPathComponent("slot-4.ss").path))
    }

    func testFailedMoveLeavesTheOriginals() throws {
        let old = try earlierBuild(states: ["slot-1.ss": "one"])
        // Something in the way: a file where the States folder should be.
        try Data().write(to: documents.appendingPathComponent("States"))
        let library = makeLibrary()
        XCTAssertEqual(read(old.appendingPathComponent("slot-1.ss")), "one")
        XCTAssertNotNil(library.games.first)

        // Cleared: the next launch moves them.
        try FileManager.default.removeItem(at: documents.appendingPathComponent("States"))
        _ = makeLibrary()
        XCTAssertEqual(read(documents.appendingPathComponent("States/Quest/slot-1.ss")), "one")
        XCTAssertFalse(FileManager.default.fileExists(atPath: old.path))
    }

    /// The moved files hash the same, so sync sends nothing.
    func testMovedStatesDontLookChangedToSync() async throws {
        let old = try earlierBuild(states: ["slot-0.ss": "resume", "slot-2.ss": "two"])
        let cloud = FolderProvider(folder: folder.appendingPathComponent("Cloud"))
        let stateURL = folder.appendingPathComponent("sync-v3.json")
        let saves = documents.appendingPathComponent("Saves")
        try FileManager.default.createDirectory(at: saves, withIntermediateDirectories: true)
        try Data("save".utf8).write(to: saves.appendingPathComponent("Quest.sav"))
        let before = LibraryCatalog(savesFolder: saves, stateFolders: ["Quest": old])
        _ = try await SaveSyncEngine(catalog: before, backupsFolder: folder.appendingPathComponent("Backups"),
                                     stateURL: stateURL, provider: cloud, deviceName: "Phone").run()
        XCTAssertEqual(cloud.uploads.count, 4, "save, two states and the manifest")

        let library = makeLibrary()
        cloud.uploads = []
        let report = try await SaveSyncEngine(catalog: LibraryCatalog(library: library),
                                              backupsFolder: folder.appendingPathComponent("Backups"),
                                              stateURL: stateURL, provider: cloud, deviceName: "Phone").run()
        XCTAssertTrue(report.uploaded.isEmpty && report.downloaded.isEmpty && report.conflicts.isEmpty)
        XCTAssertTrue(cloud.uploads.isEmpty)
    }

    /// A States folder deleted in the Files app just means no states.
    func testDeletedStatesFolderMeansNoStates() throws {
        _ = try earlierBuild(states: ["slot-1.ss": "one"])
        let library = makeLibrary()
        let game = try XCTUnwrap(library.games.first)
        try FileManager.default.removeItem(at: library.statesFolder)
        let catalog = LibraryCatalog(library: library)
        XCTAssertEqual(Array(catalog.localFiles(of: "Quest").keys), [])
        let store = SaveStateStore(folder: library.statesFolder(for: game))
        XCTAssertFalse(store.hasState(1))
        XCTAssertTrue(FileManager.default.fileExists(atPath: library.statesFolderURL(for: game).path), "made again when needed")
    }
}

/// A sync service in a local folder.
private final class FolderProvider: SaveSyncProvider {
    let folder: URL
    var uploads: [String] = []
    init(folder: URL) { self.folder = folder }
    var displayName: String { "Folder" }

    private func remote(_ path: String) -> RemoteSave? {
        let url = folder.appendingPathComponent(path)
        guard let data = try? Data(contentsOf: url) else { return nil }
        return RemoteSave(name: path, modified: SaveSyncEngine.modified(url) ?? Date(), id: path,
                          revision: (try? SaveSyncEngine.sha256(of: url)) ?? "", size: Int64(data.count))
    }

    func listSaves() async throws -> [RemoteSave] {
        let all = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil)?.allObjects as? [URL] ?? []
        let base = folder.standardizedFileURL.resolvingSymlinksInPath().pathComponents.count
        return all.filter { !$0.hasDirectoryPath }
            .compactMap { remote($0.standardizedFileURL.resolvingSymlinksInPath().pathComponents.dropFirst(base).joined(separator: "/")) }
    }

    func upload(_ local: URL, as path: String, modified: Date, replacing existing: RemoteSave?) async throws -> RemoteSave {
        uploads.append(path)
        try replaceFile(at: folder.appendingPathComponent(path), with: local)
        return remote(path)!
    }

    func download(_ remote: RemoteSave, to local: URL) async throws {
        try replaceFile(at: local, with: folder.appendingPathComponent(remote.id))
    }

    func remoteFile(at path: String) async throws -> RemoteSave? { remote(path) }
}
