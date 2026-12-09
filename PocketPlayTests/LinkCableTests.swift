// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// Two GBA games joined by the link cable. The test cartridge is made here: a
/// few dozen instructions of our own that set the link port to multiplayer
/// mode, send this cartridge's own number, and keep what both players sent
/// in work RAM.
@MainActor
final class LinkCableTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("Link-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// ARM code, assembled from: DISPCNT = bitmap mode 3; RCNT = 0; SIOCNT =
    /// multiplayer; loop { send the value at 0x08000200; start a transfer (only
    /// the parent's start counts); wait; copy SIOMULTI0 and 1 and SIOCNT to
    /// 0x02000000; paint the top half of the screen in player 1's value and the
    /// bottom half in player 2's; count the loop }.
    private static let program: [UInt32] = [
        0xE3A00301, 0xE2802C01, 0xE59F1090, 0xE1C010B0, 0xE3A01000, 0xE1C213B4, 0xE59F1084, 0xE1C212B8,
        0xE59F7080, 0xE1D730B0, 0xE3A06402, 0xE1C232BA, 0xE1D212B8, 0xE3811080, 0xE1C212B8, 0xE3A08801,
        0xE2588001, 0x0A000002, 0xE1D212B8, 0xE3110080, 0x1AFFFFFA, 0xE1D242B0, 0xE1D252B2, 0xE1C640B0,
        0xE1C650B2, 0xE1D212B8, 0xE1C610B4, 0xE3A0A406, 0xE3A0BC4B, 0xE0CA40B2, 0xE25BB001, 0x1AFFFFFC,
        0xE3A0BC4B, 0xE0CA50B2, 0xE25BB001, 0x1AFFFFFC, 0xE5969008, 0xE2899001, 0xE5869008, 0xEAFFFFE2,
        0x00000403, 0x00002003, 0x08000200,
    ]

    static func makeROM(sending value: UInt16, title: String, in folder: URL) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        func put(_ word: UInt32, at offset: Int) {
            for i in 0..<4 { rom[offset + i] = UInt8(truncatingIfNeeded: word >> (8 * UInt32(i))) }
        }
        put(0xEA00_002E, at: 0)   // b 0xC0
        for (i, c) in title.utf8.prefix(12).enumerated() { rom[0xA0 + i] = c }
        rom[0xB2] = 0x96
        var check: UInt8 = 0
        for i in 0xA0...0xBC { check = check &- rom[i] }
        rom[0xBD] = check &- 0x19
        for (i, word) in program.enumerated() { put(word, at: 0xC0 + i * 4) }
        rom[0x200] = UInt8(value & 0xFF)
        rom[0x201] = UInt8(value >> 8)
        let url = folder.appendingPathComponent("\(title).gba")
        try Data(rom).write(to: url)
        return url
    }

    private func create(_ rom: URL) throws -> OpaquePointer {
        var message = [CChar](repeating: 0, count: 256)
        let save = rom.deletingPathExtension().appendingPathExtension("sav")
        return try XCTUnwrap(emu_create_with_core(EmulationCore.mgba.kind, rom.path, save.path, nil, 48000, &message, 256),
                             String(cString: message))
    }

    private func read16(_ core: OpaquePointer, _ address: UInt32) -> UInt16 {
        var bytes = [UInt8](repeating: 0, count: 2)
        XCTAssertTrue(emu_read_memory(core, address, &bytes, 2))
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }

    private func read32(_ core: OpaquePointer, _ address: UInt32) -> UInt32 {
        var bytes = [UInt8](repeating: 0, count: 4)
        XCTAssertTrue(emu_read_memory(core, address, &bytes, 4))
        return bytes.enumerated().reduce(0) { $0 | UInt32($1.element) << (8 * UInt32($1.offset)) }
    }

    func testTwoGamesTradeOverTheCable() throws {
        let first = try create(try Self.makeROM(sending: 0x1111, title: "LINKONE", in: folder))
        let second = try create(try Self.makeROM(sending: 0x2222, title: "LINKTWO", in: folder))
        defer { emu_destroy(first); emu_destroy(second) }
        let link = try XCTUnwrap(emu_link_create(first, second))
        for _ in 0..<120 { emu_link_run_frame(link) }

        for (core, name) in [(first, "player 1"), (second, "player 2")] {
            XCTAssertEqual(read16(core, 0x0200_0000), 0x1111, "\(name) received player 1's number")
            XCTAssertEqual(read16(core, 0x0200_0002), 0x2222, "\(name) received player 2's number")
            XCTAssertGreaterThan(read32(core, 0x0200_0008), 10, "\(name) kept running")
        }
        XCTAssertEqual(read16(first, 0x0200_0004) & 0x4, 0, "player 1 is the parent")
        XCTAssertEqual(read16(second, 0x0200_0004) & 0x4, 0x4, "player 2 is the child")

        // Unplugged: each carries on alone, and nothing more arrives.
        emu_link_destroy(link)
        for _ in 0..<10 { emu_run_frame(first); emu_run_frame(second) }
        XCTAssertGreaterThan(read32(second, 0x0200_0008), 10)
    }

    /// The app's side: two sessions, player 1's thread running both, and the
    /// controls, the sound and the saves kept apart.
    func testLinkCableSessions() throws {
        let one = try Self.makeROM(sending: 0x001F, title: "RED", in: folder)
        let two = try Self.makeROM(sending: 0x7C00, title: "BLUE", in: folder)
        let gameOne = Game(id: UUID(), title: "Red", platform: .gba, romFileName: "RED.gba", dateAdded: Date())
        let gameTwo = Game(id: UUID(), title: "Blue", platform: .gba, romFileName: "BLUE.gba", dateAdded: Date())
        let cable = try LinkCable(first: (gameOne, one, folder.appendingPathComponent("1.sav")),
                                  second: (gameTwo, two, folder.appendingPathComponent("2.sav")))
        XCTAssertFalse(cable.players[0].audio.isMuted)
        XCTAssertTrue(cable.players[1].audio.isMuted, "only the game being played is heard")
        let shown = expectation(description: "player 2's screen")
        shown.assertForOverFulfill = false
        var second: VideoFrame?
        cable.players[1].onFrame = { frame in second = frame; shown.fulfill() }
        cable.start()
        wait(for: [shown], timeout: 5)
        Thread.sleep(forTimeInterval: 1)
        cable.players[0].stop()
        for core in cable.players.map(\.core) {
            XCTAssertEqual(read16(core, 0x0200_0000), 0x001F)
            XCTAssertEqual(read16(core, 0x0200_0002), 0x7C00)
            XCTAssertGreaterThan(read32(core, 0x0200_0008), 2, "kept running")
        }
        XCTAssertEqual(second?.width, 240)
        // Player 2's own screen: player 1's red over its own blue.
        let frame = try XCTUnwrap(cable.players[1].makeFrame())
        let pixels = frame.buffer.bytes.assumingMemoryBound(to: UInt32.self)
        XCTAssertEqual(pixels[240 * 20 + 10] & 0xFF_FFFF, 0x00_00FF, "red on top")
        XCTAssertEqual(pixels[240 * 140 + 10] & 0xFF_FFFF, 0xFF_0000, "blue below")
        cable.active = 1
        XCTAssertTrue(cable.players[0].audio.isMuted)
        XCTAssertFalse(cable.players[1].audio.isMuted)
        cable.close()
        XCTAssertTrue(cable.players.allSatisfy(\.isClosed))
    }

    func testOnlyTwoGBAGamesOnMGBALink() throws {
        let gba = try create(try Self.makeROM(sending: 1, title: "SOLO", in: folder))
        defer { emu_destroy(gba) }
        XCTAssertNil(emu_link_create(gba, gba), "not to itself")
        let gb = folder.appendingPathComponent("t.gb")
        try TestDevice.rom(title: "GB").write(to: gb)
        let gbCore = try create(gb)
        defer { emu_destroy(gbCore) }
        XCTAssertNil(emu_link_create(gba, gbCore), "a Game Boy game isn't a GBA")
    }

    /// Game Boy and Game Boy Color games link on one phone too, through the
    /// same link the two-phone cable uses, one frame long.
    func testGameBoyAndColorLinkOnThisPhone() throws {
        let one = try NetLinkTests.makeGBROM(parent: true, title: "GBONE", in: folder)
        let two = try NetLinkTests.makeGBROM(parent: false, title: "GBCTWO", color: true, in: folder)
        let gameOne = Game(id: UUID(), title: "One", platform: .gb, romFileName: "GBONE.gb", dateAdded: Date())
        let gameTwo = Game(id: UUID(), title: "Two", platform: .gbc, romFileName: "GBCTWO.gbc", dateAdded: Date())
        XCTAssertTrue(LinkCable.canLink(gameOne, gameTwo))
        let gba = Game(id: UUID(), title: "Adv", platform: .gba, romFileName: "a.gba", dateAdded: Date())
        XCTAssertFalse(LinkCable.canLink(gameOne, gba), "a Game Boy game doesn't link with a GBA one")
        let cable = try LinkCable(first: (gameOne, one, folder.appendingPathComponent("1.sav")),
                                  second: (gameTwo, two, folder.appendingPathComponent("2.sav")))
        cable.start()
        Thread.sleep(forTimeInterval: 2)
        cable.players[0].stop()
        var log = [UInt8](repeating: 0, count: 256)
        for (index, core) in cable.players.map(\.core).enumerated() {
            XCTAssertTrue(emu_read_memory(core, 0xC100, &log, 256))
            let breaks = (0..<256).filter { log[($0 + 1) % 256] &- log[$0] != 1 }.count
            XCTAssertEqual(breaks, 0, "player \(index + 1)'s log: \(log.prefix(16))")
        }
        cable.close()
        XCTAssertTrue(cable.players.allSatisfy(\.isClosed))
    }
}
