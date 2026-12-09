// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// Cheats, rewind, named and automatic save states.
final class PlayFeaturesTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    // MARK: Cheat codes

    private func normalized(_ code: String, _ format: CheatFormat, _ platform: GamePlatform) -> [String]? {
        if case .success(let lines) = CheatParser.normalize(code, format: format, platform: platform) { return lines }
        return nil
    }

    func testGameBoyCodesAreCheckedAndTidied() {
        XCTAssertEqual(normalized("01ff01a0", .gameShark, .gb), ["01FF01A0"])
        XCTAssertEqual(normalized("7715df\n00A-17B-C49", .gameGenie, .gbc), ["771-5DF", "00A-17B-C49"])
        XCTAssertNil(normalized("01FF01", .gameShark, .gb))
        XCTAssertEqual(normalized("771\u{2013}5DF", .gameGenie, .gb), ["771-5DF"], "a smart-punctuation dash")
        XCTAssertNil(normalized("hello", .gameGenie, .gb))
        XCTAssertNil(normalized("  \n", .gameShark, .gb))
    }

    func testGBAAndDSCodesComeInPairs() {
        XCTAssertEqual(normalized("82003a2c 0063\n", .codeBreaker, .gba), ["82003A2C 0063"])
        XCTAssertEqual(normalized("1A2B3C4D 5E6F7A8B", .gameShark, .gba), ["1A2B3C4D 5E6F7A8B"])
        XCTAssertEqual(normalized("12345678 9ABCDEF0 0FEDCBA9 87654321", .actionReplay, .nds),
                       ["12345678 9ABCDEF0", "0FEDCBA9 87654321"])
        XCTAssertNil(normalized("12345678 9ABC", .actionReplay, .nds))
        XCTAssertEqual(CheatFormat.formats(for: .n3ds), [])
    }

    func testSNESGameGenieAndProActionReplayDecode() throws {
        // Encoded with the Game Genie's alphabet and bit order (worked out by hand).
        let decoded = try XCTUnwrap(CheatParser.snesGameGenie("3CEAAD07"))
        XCTAssertEqual(decoded.address, 0x00FFC1)
        XCTAssertEqual(decoded.value, 0xEA)
        XCTAssertEqual(CheatParser.coreCode(for: Cheat(name: "", code: "DBD8-9EE8", format: .gameGenie), platform: .snes), "7e0dbf=09")
        XCTAssertEqual(CheatParser.coreCode(for: Cheat(name: "", code: "7E0DBF09", format: .proActionReplay), platform: .snes), "7e0dbf=09")
        XCTAssertNil(normalized("XXXX-XXXX", .gameGenie, .snes))
    }

    func testCheatsAreKeptBesideTheStates() {
        let store = CheatStore(statesFolder: folder)
        XCTAssertEqual(store.load(), [])
        let cheats = [Cheat(name: "Max money", code: "01FF01A0", format: .gameShark),
                      Cheat(name: "Off", code: "771-5DF", format: .gameGenie, enabled: false)]
        store.save(cheats)
        XCTAssertEqual(store.load(), cheats)
        XCTAssertEqual(store.url.lastPathComponent, "cheats.json")
    }

    // MARK: Cheats in the cores

    /// The cartridge from CoreTests: writes 5A C3 to the start of its battery RAM.
    private func makeGBROM() throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x100..<0x104, with: [0x00, 0xC3, 0x50, 0x01])
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])
        rom.replaceSubrange(0x134..<0x13C, with: Array("PPTEST".utf8) + [0, 0])
        rom[0x147] = 0x10
        rom[0x149] = 0x03
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        let program: [UInt8] = [0x3E, 0x0A, 0xEA, 0x00, 0x00, 0xAF, 0xEA, 0x00, 0x40, 0x21, 0x00, 0xA0,
                                0x36, 0x5A, 0x23, 0x36, 0xC3, 0x18, 0xFE]
        rom.replaceSubrange(0x150..<(0x150 + program.count), with: program)
        let url = folder.appendingPathComponent("test.gb")
        try Data(rom).write(to: url)
        return url
    }

    private func setCheats(_ emu: OpaquePointer, _ codes: [String]) -> [Bool] {
        var accepted = [Bool](repeating: false, count: codes.count)
        var pointers = codes.map { UnsafePointer<CChar>(strdup($0)) }
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        pointers.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
                emu_set_cheats(emu, $0, codes.count, &accepted)
            }
        }
        return accepted
    }

    /// A Game Genie code patches the game (5A becomes 77) on both Game Boy cores.
    func testGameGenieChangesTheGameOnBothGameBoyCores() throws {
        for core in [EmulationCore.mgba, .sameboy] {
            let rom = try makeGBROM()
            let save = folder.appendingPathComponent("\(core.rawValue).sav")
            var message = [CChar](repeating: 0, count: 256)
            let emu = try XCTUnwrap(emu_create_with_core(core.kind, rom.path, save.path, EmulationCore.bootROMFolder?.path,
                                                         48000, &message, message.count))
            XCTAssertEqual(setCheats(emu, ["771-5DF", "nonsense"]), [true, false], core.rawValue)
            for _ in 0..<(core == .sameboy ? 300 : 60) { emu_run_frame(emu) }
            XCTAssertTrue(emu_flush_save(emu))
            emu_destroy(emu)
            let bytes = [UInt8](try Data(contentsOf: save).prefix(2))
            XCTAssertEqual(bytes, [0x77, 0xC3], core.rawValue)
        }
    }

    func testCheatsCanBeTurnedOffAgain() throws {
        let rom = try makeGBROM()
        let save = folder.appendingPathComponent("off.sav")
        var message = [CChar](repeating: 0, count: 256)
        let emu = try XCTUnwrap(emu_create_with_core(EmuCoreMGBA, rom.path, save.path, nil, 48000, &message, message.count))
        defer { emu_destroy(emu) }
        XCTAssertEqual(setCheats(emu, ["771-5DF"]), [true])
        XCTAssertEqual(setCheats(emu, []), [])
        for _ in 0..<60 { emu_run_frame(emu) }
        XCTAssertTrue(emu_flush_save(emu))
        XCTAssertEqual([UInt8](try Data(contentsOf: save).prefix(2)), [0x5A, 0xC3])
    }

    // MARK: Rewind

    func testRewindBufferKeepsTheNewestWithinItsLimits() {
        let buffer = RewindBuffer(capacity: 3, memoryLimit: 1 << 20)
        for i in 0..<5 { buffer.push(Data(repeating: UInt8(i), count: 1000)) }
        XCTAssertEqual(buffer.count, 3)
        XCTAssertEqual(buffer.pop(), Data(repeating: 4, count: 1000))
        XCTAssertEqual(buffer.pop(), Data(repeating: 3, count: 1000))
        XCTAssertEqual(buffer.pop(), Data(repeating: 2, count: 1000))
        XCTAssertNil(buffer.pop())
        XCTAssertEqual(buffer.byteCount, 0)

        // Random (incompressible) states: the memory limit drops the oldest.
        let small = RewindBuffer(capacity: 100, memoryLimit: 10_000)
        for _ in 0..<10 { small.push(Data((0..<4000).map { _ in UInt8.random(in: 0...255) })) }
        XCTAssertLessThanOrEqual(small.byteCount, 10_000)
        XCTAssertGreaterThanOrEqual(small.count, 1)
        XCTAssertNil(RewindBuffer.plan(for: .n3ds))
    }

    func testStatesInMemoryRoundTripOnTheGameBoyCores() throws {
        for core in [EmulationCore.mgba, .sameboy] {
            let rom = try makeGBROM()
            var message = [CChar](repeating: 0, count: 256)
            let emu = try XCTUnwrap(emu_create_with_core(core.kind, rom.path, folder.appendingPathComponent("m\(core.rawValue).sav").path,
                                                         EmulationCore.bootROMFolder?.path, 48000, &message, message.count))
            defer { emu_destroy(emu) }
            for _ in 0..<10 { emu_run_frame(emu) }
            var size = 0
            let raw = try XCTUnwrap(emu_save_state_to_memory(emu, &size), core.rawValue)
            let state = Data(bytesNoCopy: raw, count: size, deallocator: .free)
            XCTAssertGreaterThan(size, 1000)
            for _ in 0..<10 { emu_run_frame(emu) }
            XCTAssertTrue(state.withUnsafeBytes { emu_load_state_from_memory(emu, $0.bindMemory(to: UInt8.self).baseAddress, size) })
            XCTAssertFalse(emu_load_state_from_memory(emu, nil, 0))
        }
    }

    /// What rewind costs: the time to take and compress a snapshot, and its size.
    /// Printed for the report; the limits are generous so a slow simulator passes.
    func testRewindSnapshotCost() throws {
        let rom = try makeGBROM()
        var message = [CChar](repeating: 0, count: 256)
        let emu = try XCTUnwrap(emu_create_with_core(EmuCoreMGBA, rom.path, folder.appendingPathComponent("cost.sav").path,
                                                     nil, 48000, &message, message.count))
        defer { emu_destroy(emu) }
        let buffer = RewindBuffer(capacity: 60, memoryLimit: 16 << 20)
        let start = CACurrentMediaTime()
        for _ in 0..<60 {
            for _ in 0..<30 { emu_run_frame(emu) }
            var size = 0
            guard let raw = emu_save_state_to_memory(emu, &size) else { return XCTFail() }
            buffer.push(Data(bytesNoCopy: raw, count: size, deallocator: .free))
        }
        let snapshot = (CACurrentMediaTime() - start) / 60
        print(String(format: "[rewind] GB: %.2f ms per snapshot incl. 30 frames; 60 snapshots = %d KB", snapshot * 1000, buffer.byteCount / 1024))
        XCTAssertLessThan(buffer.byteCount, 16 << 20)
    }

    // MARK: Save states

    private func makeState(_ store: SaveStateStore, _ slot: Int, date: Date, name: String? = nil) throws {
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try Data([1, 2, 3]).write(to: store.stateURL(slot))
        try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: store.stateURL(slot).path)
        if let name { store.rename(slot, to: name) }
    }

    func testOldSlotsAreKeptAndNamedAndNewOnesHaveTheirOwnIDs() throws {
        let store = SaveStateStore(folder: folder.appendingPathComponent("States"))
        try makeState(store, 0, date: Date(timeIntervalSince1970: 50))
        try makeState(store, 3, date: Date(timeIntervalSince1970: 100))
        try makeState(store, 7, date: Date(timeIntervalSince1970: 200))
        let id = store.newSlotID(now: Date(timeIntervalSince1970: 300))
        XCTAssertEqual(id, 300_000)
        try makeState(store, id, date: Date(timeIntervalSince1970: 300), name: "Before the boss")
        let slots = store.slots()
        XCTAssertEqual(slots.map(\.index), [0, id, 7, 3], "resume point, then newest first")
        XCTAssertEqual(slots.map(\.name), ["Resume Point", "Before the boss", "Slot 7", "Slot 3"])
        XCTAssertEqual(SaveStateStore.slotIDs(in: store.folder), [0, 3, 7, id])

        store.setLocked(7, true)
        XCTAssertTrue(store.slot(7).locked)
        store.rename(7, to: "  ")
        XCTAssertEqual(store.name(of: 7), "Slot 7")
        XCTAssertTrue(store.isLocked(7), "renaming keeps the lock")
        XCTAssertNotEqual(store.newSlotID(now: Date(timeIntervalSince1970: 300)), id, "never an id in use")
    }

    func testAutomaticStatesKeepTheLastFiveAndCanBeKept() throws {
        let store = SaveStateStore(folder: folder.appendingPathComponent("Auto"))
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        for i in 1...7 {
            let url = store.autoURL(i * 1000, ext: "ss")
            try Data([UInt8(i)]).write(to: url)
            try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: Double(i))], ofItemAtPath: url.path)
        }
        store.pruneAutomatic()
        XCTAssertEqual(store.automaticSlots().map(\.index), [7000, 6000, 5000, 4000, 3000])
        XCTAssertTrue(store.slots().isEmpty, "automatic states aren't save states")
        XCTAssertTrue(SaveStateStore.slotIDs(in: store.folder).isEmpty, "and so don't sync")

        let kept = try XCTUnwrap(store.keepAutomatic(7000, now: Date(timeIntervalSince1970: 10)))
        XCTAssertEqual(store.automaticSlots().count, 4)
        XCTAssertEqual(store.slots().map(\.index), [kept])
        XCTAssertTrue(store.name(of: kept).hasPrefix("Automatic, "))
        XCTAssertEqual(try Data(contentsOf: store.stateURL(kept)), Data([7]))
    }
}

/// Named states (with their new ids) and cheats sync like the rest.
@MainActor
final class PlayFeaturesSyncTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("PlaySync-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testNamedStatesAndCheatsSyncButAutomaticStatesDont() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        let store = SaveStateStore(folder: phone.library.statesFolder(for: mine))
        let id = store.newSlotID(now: Date(timeIntervalSince1970: 1_765_000_000))
        try FileManager.default.createDirectory(at: store.folder, withIntermediateDirectories: true)
        try Data([9, 9]).write(to: store.stateURL(id))
        store.rename(id, to: "Before the boss")
        store.setLocked(id, true)
        try Data([5]).write(to: store.autoURL(1, ext: "ss"))
        CheatStore(statesFolder: store.folder).save([Cheat(name: "Money", code: "01FF01A0", format: .gameShark)])

        _ = try await phone.sync(cloud)
        XCTAssertNotNil(cloud.record(.cheats(mine.sha1!)))
        _ = try await tablet.sync(cloud)
        let theirStore = SaveStateStore(folder: tablet.library.statesFolder(for: theirs))
        XCTAssertEqual(theirStore.slots().map(\.name), ["Before the boss"])
        XCTAssertTrue(theirStore.isLocked(id))
        XCTAssertTrue(theirStore.automaticSlots().isEmpty)
        XCTAssertEqual(CheatStore(statesFolder: theirStore.folder).load().map(\.name), ["Money"])

        // A cheat turned off on the tablet reaches the phone.
        var cheats = CheatStore(statesFolder: theirStore.folder).load()
        cheats[0].enabled = false
        CheatStore(statesFolder: theirStore.folder).save(cheats)
        _ = try await tablet.sync(cloud)
        _ = try await phone.sync(cloud)
        XCTAssertEqual(CheatStore(statesFolder: store.folder).load().first?.enabled, false)

        // Deleting all save states leaves the cheats.
        phone.library.deleteStates(of: mine)
        XCTAssertEqual(CheatStore(statesFolder: store.folder).load().count, 1)
        XCTAssertTrue(store.slots().isEmpty)
    }
}
