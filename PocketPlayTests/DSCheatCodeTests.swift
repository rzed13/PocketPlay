// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// A long DS Action Replay code as players paste it: lower-case, a key condition
/// (L+R), a pointer, and an E0 block whose length isn't a whole number of lines.
final class DSCheatCodeTests: XCTestCase {
    /// Pokémon Platinum (US) "All Items": hold L+R and every item goes into the bag.
    static var allItems: String {
        let items = Array(0x44...0x70) + [0x87, 0x88] + Array(0xD5...0x147)
        var lines = ["94000130 fcff0000", "b2101d40 00000000", "e0000644 00000294"]
        for i in stride(from: 0, to: items.count, by: 2) {
            lines.append(String(format: "03e3%04x 03e3%04x", items[i], items[i + 1]))
        }
        lines += ["00000000 00000000", "00000000 00000000", "d2000000 00000000"]
        return lines.joined(separator: "\n")
    }

    func testLongKeyConditionalCodeIsAcceptedWhole() throws {
        let code = Self.allItems
        XCTAssertEqual(code.split(separator: "\n").count, 87)
        guard case .success(let lines) = CheatParser.normalize(code, format: .actionReplay, platform: .nds) else {
            return XCTFail("refused")
        }
        XCTAssertEqual(lines.count, 87)
        XCTAssertEqual(lines.first, "94000130 FCFF0000")
        XCTAssertEqual(lines.last, "D2000000 00000000")
        // The core gets every word: the E0 block's 0x294 bytes take 83 lines after it.
        let core = try XCTUnwrap(CheatParser.coreCode(for: Cheat(name: "All Items", code: code, format: .actionReplay), platform: .nds))
        let words = core.split(whereSeparator: { $0 == " " || $0 == "\n" })
        XCTAssertEqual(words.count, 87 * 2)
        XCTAssertEqual((0x294 + 7) / 8, 83)
        XCTAssertEqual(87 - 3 - 83, 1, "only the terminator follows the block")
        // Pasted with Windows line ends, tabs or upper case, it's the same code.
        let messy = code.replacingOccurrences(of: "\n", with: "\r\n").replacingOccurrences(of: " ", with: "\t").replacingOccurrences(of: "\n", with: "\u{00A0}\n")
        guard case .success(let again) = CheatParser.normalize(messy, format: .actionReplay, platform: .nds) else {
            return XCTFail("refused when pasted with CR LF, tabs and no-break spaces")
        }
        XCTAssertEqual(again, lines)
    }
}
