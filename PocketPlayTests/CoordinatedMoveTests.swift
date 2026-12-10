// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Renaming a game moves its iCloud folder with file coordination. In 0.10.0 the
/// move was announced on a second coordinator, which raises an exception that ends
/// the app: every rename with iCloud sync crashed. (Before the fix this test ends
/// the test run with the same exception.)
final class CoordinatedMoveTests: XCTestCase {
    func testMovingAGameFolderLikeARename() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent("CoordinatedMove-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let old = root.appendingPathComponent("Saves/Super Mario World (a1b2c3)", isDirectory: true)
        let new = root.appendingPathComponent("Saves/Mario's World (a1b2c3)", isDirectory: true)
        try fm.createDirectory(at: old, withIntermediateDirectories: true)
        try Data("save".utf8).write(to: old.appendingPathComponent("save-a1b2c3.sav"))

        try ICloudDriveProvider.coordinatedMove(old, to: new)

        XCTAssertFalse(fm.fileExists(atPath: old.path))
        XCTAssertEqual(try Data(contentsOf: new.appendingPathComponent("save-a1b2c3.sav")), Data("save".utf8))
    }

    func testAFailedMoveThrowsInsteadOfCrashing() {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent("CoordinatedMove-\(UUID().uuidString)")
        XCTAssertThrowsError(try ICloudDriveProvider.coordinatedMove(root.appendingPathComponent("missing"),
                                                                     to: root.appendingPathComponent("elsewhere")))
    }
}
