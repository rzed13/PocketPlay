// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// The link cable between two phones, without the phones: two games here, a
/// pretend network between them that can be slow, uneven or cut, and test
/// cartridges of our own (the GBA one from LinkCableTests, and a Game Boy one
/// made below).
@MainActor
final class NetLinkTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("NetLink-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    /// The network: each packet arrives `latency` ticks (frames) after it's
    /// sent, plus up to `jitter` more, so packets can overtake each other.
    final class Wire {
        var latency = 0, jitter = 0, cut = false
        private var inFlight: [(due: Int, to: Int, data: [UInt8])] = []
        private var random = SystemRandomNumberGenerator()

        func send(_ data: [UInt8], to side: Int, now: Int) {
            guard !cut else { return }
            let extra = jitter > 0 ? Int.random(in: 0...jitter, using: &random) : 0
            inFlight.append((now + latency + extra, side, data))
        }

        func deliver(now: Int, to links: [OpaquePointer]) {
            let due = inFlight.filter { $0.due <= now }
            inFlight.removeAll { $0.due <= now }
            for packet in due {
                packet.data.withUnsafeBufferPointer {
                    XCTAssertTrue(emu_netlink_receive(links[packet.to], $0.baseAddress, $0.count))
                }
            }
        }
    }

    /// Runs `ticks` ticks: each side runs a frame if it may, and sends its packet.
    /// Returns how many frames each ran.
    @discardableResult
    private func run(_ links: [OpaquePointer], wire: Wire, ticks: Int, from start: Int = 0) -> [Int] {
        var ran = [0, 0]
        var packet = [UInt8](repeating: 0, count: Int(EMU_NET_LINK_MAX_PACKET))
        for tick in start..<(start + ticks) {
            wire.deliver(now: tick, to: links)
            for side in 0..<2 where emu_netlink_ready(links[side]) {
                let length = packet.withUnsafeMutableBufferPointer {
                    emu_netlink_run_frame(links[side], $0.baseAddress, $0.count)
                }
                XCTAssertGreaterThan(length, 0)
                wire.send(Array(packet[0..<length]), to: 1 - side, now: tick)
                ran[side] += 1
            }
        }
        return ran
    }

    private func create(_ rom: URL) throws -> OpaquePointer {
        var message = [CChar](repeating: 0, count: 256)
        let save = rom.deletingPathExtension().appendingPathExtension("sav")
        return try XCTUnwrap(emu_create_with_core(EmulationCore.mgba.kind, rom.path, save.path, nil, 48000, &message, 256),
                             String(cString: message))
    }

    private func read(_ core: OpaquePointer, _ address: UInt32, _ count: Int) -> [UInt8] {
        var bytes = [UInt8](repeating: 0, count: count)
        XCTAssertTrue(emu_read_memory(core, address, &bytes, count))
        return bytes
    }

    private func read16(_ core: OpaquePointer, _ address: UInt32) -> UInt16 {
        let b = read(core, address, 2)
        return UInt16(b[0]) | UInt16(b[1]) << 8
    }

    // MARK: Game Boy Advance

    private func gbaPair(delay: Int32) throws -> (cores: [OpaquePointer], links: [OpaquePointer]) {
        let one = try create(try LinkCableTests.makeROM(sending: 0x1111, title: "LINKONE", in: folder))
        let two = try create(try LinkCableTests.makeROM(sending: 0x2222, title: "LINKTWO", in: folder))
        let links = [try XCTUnwrap(emu_netlink_create(one, 0, delay)), try XCTUnwrap(emu_netlink_create(two, 1, delay))]
        return ([one, two], links)
    }

    private func close(_ pair: (cores: [OpaquePointer], links: [OpaquePointer])) {
        pair.links.forEach { emu_netlink_destroy($0) }
        pair.cores.forEach { emu_destroy($0) }
    }

    /// What each GBA test cartridge last received: (player 1's word, player 2's word).
    private func received(_ core: OpaquePointer) -> (UInt16, UInt16) {
        (read16(core, 0x0200_0000), read16(core, 0x0200_0002))
    }

    func testGBAGamesTradeAcrossTheWire() throws {
        let pair = try gbaPair(delay: 3)
        defer { close(pair) }
        let ran = run(pair.links, wire: Wire(), ticks: 120)
        XCTAssertEqual(ran, [120, 120], "a quick network never holds a game up")
        XCTAssertTrue(received(pair.cores[0]) == (0x1111, 0x2222), "player 1 got player 2's word")
        XCTAssertTrue(received(pair.cores[1]) == (0x1111, 0x2222), "player 2 got player 1's word")
        // Player 2 learned which end of the cable it's on.
        XCTAssertEqual((read16(pair.cores[1], 0x0200_0004) >> 4) & 3, 1)
        var started: UInt32 = 0, replayed: UInt32 = 0
        emu_netlink_counts(pair.links[0], &started, nil)
        emu_netlink_counts(pair.links[1], nil, &replayed)
        XCTAssertGreaterThan(started, 15)
        XCTAssertGreaterThan(replayed, 15)
        XCTAssertLessThanOrEqual(started - replayed, 3 * 2, "every transfer reaches the other side, a few frames on")
    }

    func testSlowAndUnevenNetworkHoldsTheGamesTogether() throws {
        let pair = try gbaPair(delay: 3)
        defer { close(pair) }
        let wire = Wire()
        wire.latency = 5   // longer than the cable: the games wait for it
        wire.jitter = 4
        let ran = run(pair.links, wire: wire, ticks: 300)
        XCTAssertGreaterThan(ran[0], 60, "still playing")
        XCTAssertLessThan(ran[0], 300, "waiting for the other phone sometimes")
        XCTAssertLessThanOrEqual(abs(Int(emu_netlink_frame(pair.links[0])) - Int(emu_netlink_frame(pair.links[1]))), 3,
                                 "never more than the cable's length apart")
        XCTAssertTrue(received(pair.cores[0]) == (0x1111, 0x2222))
        XCTAssertTrue(received(pair.cores[1]) == (0x1111, 0x2222))
    }

    func testCutWireStopsAndUnpluggingLetsTheGameGoOn() throws {
        let pair = try gbaPair(delay: 2)
        defer { pair.cores.forEach { emu_destroy($0) } }
        let wire = Wire()
        run(pair.links, wire: wire, ticks: 30)
        wire.cut = true
        let ran = run(pair.links, wire: wire, ticks: 30, from: 30)
        XCTAssertLessThanOrEqual(ran[0], 2, "a game stops within the cable's length of losing the other")
        XCTAssertFalse(emu_netlink_ready(pair.links[0]))
        // Unplugged, the game runs on alone.
        pair.links.forEach { emu_netlink_destroy($0) }
        let before = read(pair.cores[0], 0x0200_0008, 4)
        for _ in 0..<30 { emu_run_frame(pair.cores[0]) }
        XCTAssertNotEqual(read(pair.cores[0], 0x0200_0008, 4), before, "player 1 kept running")
    }

    func testBrokenPacketsAreRefused() throws {
        let pair = try gbaPair(delay: 2)
        defer { close(pair) }
        let junk: [[UInt8]] = [[], [1, 2, 3], Array(repeating: 0xFF, count: 40),
                               [0x50, 0x4C, 1, 1] + Array(repeating: 0, count: 12) + [200, 0]]
        for packet in junk {
            packet.withUnsafeBufferPointer { XCTAssertFalse(emu_netlink_receive(pair.links[0], $0.baseAddress, $0.count)) }
        }
        XCTAssertNil(emu_netlink_create(pair.cores[0], 2, 2), "two players only")
    }

    // MARK: Game Boy

    /// A Game Boy cartridge of our own (SM83 code): it sends a byte over the
    /// link, waits for the transfer, and keeps what it received at 0xC000 and in
    /// a 256-byte log at 0xC100. The parent (internal clock) sends 0, 1, 2…,
    /// pausing a moment between bytes as games do; the other end (external
    /// clock) sends back each byte it received.
    static func makeGBROM(parent: Bool, title: String, color: Bool = false, in folder: URL) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom[0x100...0x103] = [0x00, 0xC3, 0x50, 0x01]   // nop; jp $0150
        rom[0x104...0x107] = [0xCE, 0xED, 0x66, 0x66]   // the start of the header ID the cores check
        for (i, c) in title.utf8.prefix(11).enumerated() { rom[0x134 + i] = c }
        if color { rom[0x143] = 0x80 }
        let next: [UInt8] = parent ? [0xFA, 0x01, 0xC0, 0x3C, 0xEA, 0x01, 0xC0]   // counter + 1
                                   : [0xFA, 0x00, 0xC0, 0x00, 0xEA, 0x01, 0xC0]   // send back what came
        let code: [UInt8] = [
            0xF3, 0x31, 0xFE, 0xFF, 0x3E, 0x00, 0xEA, 0x01, 0xC0, 0x21, 0x00, 0xC1,   // di; sp; counter = 0; hl = log
            0xFA, 0x01, 0xC0, 0xE0, 0x01,                                         // loop: SB = counter
            0x3E, parent ? 0x81 : 0x80, 0xE0, 0x02,                               // SC: start (parent clocks it)
            0xF0, 0x02, 0xCB, 0x7F, 0x20, 0xFA,                                   // wait while SC bit 7
            0xF0, 0x01, 0xEA, 0x00, 0xC0,                                         // received -> $C000
        ] + next + [
            0xFA, 0x00, 0xC0, 0x22,                                               // log it
            0x7C, 0xFE, 0xC2, 0x20, 0x02, 0x26, 0xC1,                             // wrap the log
        ] + (parent ? [0x06, 0x40, 0x05, 0x20, 0xFD]                              // a breath for the other end,
                    : [0x00, 0x00, 0x00, 0x00, 0x00]) + [                         // as games give it
            0x18, 0xD3,                                                           // jr loop
        ]
        rom.replaceSubrange(0x150..<(0x150 + code.count), with: code)
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        let url = folder.appendingPathComponent("\(title).\(color ? "gbc" : "gb")")
        try Data(rom).write(to: url)
        return url
    }

    /// The 256-byte log goes up by one every time: nothing lost, doubled or out of order.
    private func assertUnbroken(_ log: [UInt8], _ who: String, file: StaticString = #filePath, line: UInt = #line) {
        let steps = (0..<256).filter { log[($0 + 1) % 256] &- log[$0] != 1 }.count
        XCTAssertEqual(steps, 0, "\(who)'s log: \(log.prefix(24))…", file: file, line: line)
    }

    private func gbPair(delay: Int32, color: Bool = false) throws -> (cores: [OpaquePointer], links: [OpaquePointer]) {
        let one = try create(try Self.makeGBROM(parent: true, title: "GBLINKONE", in: folder))
        let two = try create(try Self.makeGBROM(parent: false, title: "GBLINKTWO", color: color, in: folder))
        let links = [try XCTUnwrap(emu_netlink_create(one, 0, delay)), try XCTUnwrap(emu_netlink_create(two, 1, delay))]
        return ([one, two], links)
    }

    func testGameBoyBytesArriveInOrder() throws {
        let pair = try gbPair(delay: 2)
        defer { close(pair) }
        run(pair.links, wire: Wire(), ticks: 180)
        let parentLog = read(pair.cores[0], 0xC100, 256), otherLog = read(pair.cores[1], 0xC100, 256)
        assertUnbroken(otherLog, "the other Game Boy")   // every byte the parent sent
        assertUnbroken(parentLog, "the parent")          // every byte sent back
        let sent = read(pair.cores[0], 0xC001, 1)[0]
        XCTAssertGreaterThan(Int(sent &- read(pair.cores[1], 0xC000, 1)[0]), 0, "the other end is a little behind")
    }

    func testGameBoyAndGameBoyColorLinkOverASlowNetwork() throws {
        let pair = try gbPair(delay: 3, color: true)
        defer { close(pair) }
        let wire = Wire()
        wire.latency = 4
        wire.jitter = 3
        run(pair.links, wire: wire, ticks: 400)
        assertUnbroken(read(pair.cores[1], 0xC100, 256), "the Game Boy Color")
        assertUnbroken(read(pair.cores[0], 0xC100, 256), "the Game Boy")
    }
}
