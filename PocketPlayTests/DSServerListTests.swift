// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// The DS online server list published in the repository.
final class DSServerListTests: XCTestCase {
    private func json(_ entries: [[String: String]]) throws -> Data {
        try JSONSerialization.data(withJSONObject: entries)
    }

    private let good = ["name": "Server", "address": "5.161.56.11", "about": "A server.", "website": "https://example.org"]

    func testValidListIsAccepted() throws {
        let list = try XCTUnwrap(DSOnline.validList(from: try json([good])))
        XCTAssertEqual(list.map(\.address), ["5.161.56.11"])
    }

    func testAnyBadEntryRejectsTheList() throws {
        var badAddress = good; badAddress["address"] = "127.0.0.1"
        var noName = good; noName["name"] = " "
        var missing = good; missing["website"] = nil
        var other = good; other["address"] = "8.8.8.8"
        XCTAssertNil(DSOnline.validList(from: try json([other, badAddress])))
        XCTAssertNil(DSOnline.validList(from: try json([noName])))
        XCTAssertNil(DSOnline.validList(from: try json([missing])))
        XCTAssertNil(DSOnline.validList(from: try json([good, good])), "repeated address")
        XCTAssertNil(DSOnline.validList(from: try json([])))
        XCTAssertNil(DSOnline.validList(from: Data("not json".utf8)))
    }

    /// The published file must be valid and match the built-in list.
    func testRepositoryFileMatchesBuiltInList() throws {
        let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("ds-wfc-servers.json")
        let list = try XCTUnwrap(DSOnline.validList(from: try Data(contentsOf: file)))
        XCTAssertEqual(list, DSOnline.builtIn)
    }
}
