// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import XCTest
@testable import PocketPlay

/// The library's swipeable pages: which exist, their order, and their games' order.
final class LibraryPageTests: XCTestCase {
    private func game(_ title: String, _ platform: GamePlatform, added: TimeInterval, played: TimeInterval? = nil) -> Game {
        Game(id: UUID(), title: title, platform: platform, romFileName: "\(title).rom",
             dateAdded: Date(timeIntervalSince1970: added), lastPlayed: played.map { Date(timeIntervalSince1970: $0) })
    }

    func testPagesAreRecentThenConsolesThatHaveGames() {
        let games = [game("Gold", .gbc, added: 1), game("Ruby", .gba, added: 2)]
        XCTAssertEqual(LibraryPage.pages(for: games), [.recent, .console(.gbc), .console(.gba)])
        XCTAssertEqual(LibraryPage.pages(for: []), [.recent])
        XCTAssertEqual(LibraryPage.console(.gb).title, "Game Boy")
        XCTAssertEqual(LibraryPage.console(.gbc).title, "Game Boy Color")
        XCTAssertEqual(LibraryPage.console(.gba).title, "Game Boy Advance")
    }

    func testGamesAreMostRecentFirstWithTitleAsTieBreak() {
        let games = [
            game("Zeta", .gb, added: 10), game("Alpha", .gb, added: 10),
            game("Old but played", .gb, added: 1, played: 50), game("Advance", .gba, added: 30),
        ]
        XCTAssertEqual(LibraryPage.recent.games(from: games).map(\.title),
                       ["Old but played", "Advance", "Alpha", "Zeta"])
        XCTAssertEqual(LibraryPage.console(.gb).games(from: games).map(\.title), ["Old but played", "Alpha", "Zeta"])
        XCTAssertEqual(LibraryPage.console(.gba).games(from: games).map(\.title), ["Advance"])
        XCTAssertEqual(LibraryPage.console(.gbc).games(from: games), [])
    }

    func testRememberedPageFallsBackToRecentWhenItsConsoleIsEmpty() {
        let games = [game("Ruby", .gba, added: 1)]
        XCTAssertEqual(LibraryPage.resolve("gba", games: games), .console(.gba))
        XCTAssertEqual(LibraryPage.resolve("gb", games: games), .recent)
        XCTAssertEqual(LibraryPage.resolve("recent", games: games), .recent)
        XCTAssertEqual(LibraryPage.resolve("nonsense", games: games), .recent)
        XCTAssertEqual(LibraryPage(rawValue: LibraryPage.console(.gbc).rawValue), .console(.gbc))
    }
}
