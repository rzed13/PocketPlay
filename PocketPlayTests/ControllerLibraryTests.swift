// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Browsing the library with a game controller, and Shortcuts.
final class ControllerLibraryTests: XCTestCase {
    func testButtonsActOnceAndDirectionsRepeat() {
        var reader = LibraryGamepadReader()
        XCTAssertEqual(reader.update(["buttonA"], at: 0), [.play])
        XCTAssertEqual(reader.update(["buttonA"], at: 0.1), [], "held, not pressed again")
        XCTAssertEqual(reader.update([], at: 0.2), [])
        XCTAssertEqual(reader.update(["leftShoulder"], at: 0.3), [.page(-1)])
        XCTAssertEqual(reader.update(["rightTrigger"], at: 0.4), [.page(1)])
        XCTAssertEqual(reader.update(["buttonY", "buttonX"], at: 0.5), [.favorite, .info])
        XCTAssertEqual(reader.update(["buttonB"], at: 0.6), [.back])

        XCTAssertEqual(reader.update(["dpad.right"], at: 1), [.move(dx: 1, dy: 0)])
        XCTAssertNil(reader.tick(at: 1.2), "a pause before repeating")
        XCTAssertEqual(reader.tick(at: 1.45), .move(dx: 1, dy: 0))
        XCTAssertNil(reader.tick(at: 1.5))
        XCTAssertEqual(reader.tick(at: 1.6), .move(dx: 1, dy: 0))
        XCTAssertEqual(reader.update(["leftStick.down"], at: 1.7), [.move(dx: 0, dy: 1)], "the stick works too")
        XCTAssertEqual(reader.update([], at: 1.8), [])
        XCTAssertNil(reader.tick(at: 3))
    }

    func testMovingThroughTheGrid() {
        XCTAssertEqual(LibraryGrid.columns(width: 402), 2)
        XCTAssertEqual(LibraryGrid.columns(width: 1180), 7)
        XCTAssertEqual(LibraryGrid.columns(width: 100), 1)
        // 7 games, 3 across: rows 0 1 2 / 3 4 5 / 6
        XCTAssertEqual(LibraryGrid.move(from: nil, dx: 1, dy: 0, count: 7, columns: 3), 0, "the first press lands on the first")
        XCTAssertEqual(LibraryGrid.move(from: 0, dx: 1, dy: 0, count: 7, columns: 3), 1)
        XCTAssertEqual(LibraryGrid.move(from: 1, dx: 0, dy: 1, count: 7, columns: 3), 4)
        XCTAssertEqual(LibraryGrid.move(from: 4, dx: 0, dy: 1, count: 7, columns: 3), 6, "down to the short last row")
        XCTAssertEqual(LibraryGrid.move(from: 6, dx: 0, dy: 1, count: 7, columns: 3), 6, "nothing below")
        XCTAssertEqual(LibraryGrid.move(from: 1, dx: 0, dy: -1, count: 7, columns: 3), 1, "nothing above")
        XCTAssertEqual(LibraryGrid.move(from: 6, dx: 1, dy: 0, count: 7, columns: 3), 6)
        XCTAssertEqual(LibraryGrid.move(from: 3, dx: -1, dy: 0, count: 7, columns: 3), 2, "left wraps to the row above")
        XCTAssertNil(LibraryGrid.move(from: nil, dx: 1, dy: 0, count: 0, columns: 3))
    }

    func testShortcutsFindGamesAndTheOnePlayedLast() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let old = Game(id: UUID(), title: "Old", platform: .gb, romFileName: "o.gb", dateAdded: Date(timeIntervalSince1970: 1),
                       lastPlayed: Date(timeIntervalSince1970: 10))
        let new = Game(id: UUID(), title: "New", platform: .gba, romFileName: "n.gba", dateAdded: Date(timeIntervalSince1970: 2),
                       lastPlayed: Date(timeIntervalSince1970: 20))
        let never = Game(id: UUID(), title: "Never", platform: .snes, romFileName: "x.sfc", dateAdded: Date(timeIntervalSince1970: 30),
                         lastPlayed: nil)
        try JSONEncoder().encode([old, never, new]).write(to: folder.appendingPathComponent("library.json"))
        let games = ShortcutGames.load(from: folder)
        XCTAssertEqual(games.count, 3)
        XCTAssertEqual(ShortcutGames.lastPlayed(games)?.title, "New")
        XCTAssertNil(ShortcutGames.lastPlayed([never]), "nothing played yet")
        XCTAssertEqual(GameEntity(new).console, "GBA")
        XCTAssertTrue(ShortcutGames.load(from: folder.appendingPathComponent("missing")).isEmpty)
    }
}
