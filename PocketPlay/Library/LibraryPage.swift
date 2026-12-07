// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// A page of the library: every game, or one console's games.
enum LibraryPage: Hashable {
    case recent
    case console(GamePlatform)

    static let storageKey = "library.page"

    var title: String {
        switch self {
        case .recent: return "Recent"
        case .console(.gb): return "Game Boy"
        case .console(.gbc): return "Game Boy Color"
        case .console(.gba): return "Game Boy Advance"
        }
    }

    /// Stored form, for remembering the last page.
    var rawValue: String {
        switch self {
        case .recent: return "recent"
        case .console(let platform): return platform.rawValue
        }
    }

    init(rawValue: String) {
        self = GamePlatform(rawValue: rawValue).map(LibraryPage.console) ?? .recent
    }

    /// Recent first, then a page for each console that has games, in console order.
    static func pages(for games: [Game]) -> [LibraryPage] {
        [.recent] + GamePlatform.allCases.filter { platform in games.contains { $0.platform == platform } }
            .map(LibraryPage.console)
    }

    /// The page to show: the remembered one if it still has games, otherwise Recent.
    static func resolve(_ stored: String, games: [Game]) -> LibraryPage {
        let page = LibraryPage(rawValue: stored)
        return pages(for: games).contains(page) ? page : .recent
    }

    /// This page's games, most recently opened (or added) first, then by title.
    func games(from all: [Game]) -> [Game] {
        all.filter { game in
            if case .console(let platform) = self { return game.platform == platform }
            return true
        }
        .sorted { a, b in
            let ra = a.lastPlayed ?? a.dateAdded, rb = b.lastPlayed ?? b.dateAdded
            if ra != rb { return ra > rb }
            return a.title.localizedStandardCompare(b.title) == .orderedAscending
        }
    }
}
