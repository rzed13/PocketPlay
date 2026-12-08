// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Box art lookup: reading the game code from each console's header, and the
/// No-Intro list formats for DS and 3DS (no network).
final class ArtworkHeaderTests: XCTestCase {
    private func put(_ text: String, at offset: Int, in data: inout Data) {
        data.replaceSubrange(offset..<(offset + text.utf8.count), with: Data(text.utf8))
    }

    private func put32(_ value: UInt32, at offset: Int, in data: inout Data) {
        for i in 0..<4 { data[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * UInt32(i))) }
    }

    func testDSGameCode() {
        var data = Data(count: 0x200)
        put("POKEMON PL", at: 0, in: &data)
        put("CPUE", at: 0x0C, in: &data)
        let header = GameHeader(data, platform: .nds)
        XCTAssertEqual(header.title, "POKEMON PL")
        XCTAssertEqual(header.serial, "CPUE")
    }

    func testThreeDSProductCodeFromCartridgeCXIAndCIA() {
        // .3ds / .cci: NCSD, partition 0 at 0x4000 (0x20 media units).
        var cci = Data(count: 0x4200)
        put("NCSD", at: 0x100, in: &cci)
        put32(0x20, at: 0x120, in: &cci)
        put("NCCH", at: 0x4100, in: &cci)
        put("CTR-P-AMKE", at: 0x4150, in: &cci)
        XCTAssertEqual(GameHeader(cci, platform: .n3ds).serial, "AMKE")

        // .cxi: the NCCH itself.
        var cxi = Data(count: 0x200)
        put("NCCH", at: 0x100, in: &cxi)
        put("CTR-P-ABCP", at: 0x150, in: &cxi)
        XCTAssertEqual(GameHeader(cxi, platform: .n3ds).serial, "ABCP")

        // .cia: header (0x2020), certificates, ticket and TMD, each 64-byte aligned.
        var cia = Data(count: 0x6000)
        put32(0x2020, at: 0, in: &cia)
        put32(0xA00, at: 8, in: &cia)
        put32(0x350, at: 12, in: &cia)
        put32(0xB34, at: 16, in: &cia)
        let content = 0x2040 + 0xA00 + 0x380 + 0xB40
        put("NCCH", at: content + 0x100, in: &cia)
        put("CTR-P-AXYJ", at: content + 0x150, in: &cia)
        XCTAssertEqual(GameHeader(cia, platform: .n3ds).serial, "AXYJ")

        XCTAssertNil(GameHeader(Data(count: 0x400), platform: .n3ds).serial, "no header, no code")
    }

    func testSNESTitleAndCopierHeader() {
        var rom = Data(count: 0x8000)
        put("PLATFORM QUEST       ", at: 0x7FC0, in: &rom)
        XCTAssertEqual(GameHeader(rom, platform: .snes).title, "PLATFORM QUEST")
        let withCopier = Data(count: 512) + rom
        XCTAssertEqual(GameHeader(withCopier, platform: .snes).title, "PLATFORM QUEST")
        XCTAssertEqual(ArtworkService.checksum(withCopier, platform: .snes), CRC32.checksum(rom),
                       "the copier header isn't part of the dump")
    }

    func testChecksums() {
        XCTAssertEqual(CRC32.checksum(Data("123456789".utf8)), 0xCBF43926)
        XCTAssertNil(ArtworkService.checksum(Data(count: 64), platform: .n3ds), "lists checksum encrypted 3DS dumps")
        XCTAssertNotNil(ArtworkService.checksum(Data(count: 64), platform: .nds))
    }

    func testSerialsMatchHeaderCodes() {
        XCTAssertEqual(ArtworkService.serialKeys("CTR-P-AMKP"), ["CTR-P-AMKP", "AMKP"])
        XCTAssertEqual(ArtworkService.serialKeys("AMCP"), ["AMCP"])
        XCTAssertEqual(ArtworkService.serialKeys("CPUE, CPUP"), ["CPUE", "CPUP"])
    }

    func testEachConsoleUsesItsOwnLists() {
        XCTAssertEqual(ArtworkService.systems(for: .nds), ["Nintendo - Nintendo DS"])
        XCTAssertEqual(ArtworkService.systems(for: .n3ds), ["Nintendo - Nintendo 3DS"])
        XCTAssertEqual(ArtworkService.systems(for: .snes), ["Nintendo - Super Nintendo Entertainment System"])
        for platform in GamePlatform.allCases { XCTAssertFalse(ArtworkService.systems(for: platform).isEmpty) }
    }

    func testParsesDSAnd3DSListEntries() {
        let text = """
        game (
        \tname "Pokemon - Platinum Version (USA)"
        \tregion "USA"
        \tserial "CPUE"
        \trom ( name "Pokemon - Platinum Version (USA).nds" size 134217728 crc 9253921D md5 0 sha1 0 serial "CPUE" )
        )
        game (
        \tname "Mario Kart 7 (Europe)"
        \tserial "CTR-P-AMKP"
        \trom ( name "Mario Kart 7 (Europe).3ds" size 536870912 crc 584813DB serial "CTR-P-AMKP" )
        )
        """
        let records = ArtworkService.parseDat(text)
        XCTAssertEqual(records.map(\.name), ["Pokemon - Platinum Version (USA)", "Mario Kart 7 (Europe)"])
        XCTAssertEqual(records.map(\.serial), ["CPUE", "CTR-P-AMKP"])
        XCTAssertEqual(records.first?.crc, 0x9253921D)
    }
}
