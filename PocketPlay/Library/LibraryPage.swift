// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A page of the library: recently played, favorites, or one console's games.
enum LibraryPage: Hashable {
    case recent
    case favorites
    case console(GamePlatform)

    static let storageKey = "library.page"
    /// Settings › Library: whether the Recent and Favorites pages are shown.
    static let showRecentKey = "library.showRecent"
    static let showFavoritesKey = "library.showFavorites"

    var title: String {
        switch self {
        case .recent: return "Recent"
        case .favorites: return "Favorites"
        case .console(let platform): return platform.displayName
        }
    }

    /// Stored form, for remembering the last page.
    var rawValue: String {
        switch self {
        case .recent: return "recent"
        case .favorites: return "favorites"
        case .console(let platform): return platform.rawValue
        }
    }

    init(rawValue: String) {
        if rawValue == "favorites" {
            self = .favorites
        } else {
            self = GamePlatform(rawValue: rawValue).map(LibraryPage.console) ?? .recent
        }
    }

    /// Recent, Favorites (when something is starred), then a page for each
    /// console that has games, in console order. Recent and Favorites can be
    /// turned off in Settings; with nothing else to show, Recent stays.
    static func pages(for games: [Game], favorites: Set<UUID> = [], showRecent: Bool = true,
                      showFavorites: Bool = true) -> [LibraryPage] {
        var pages: [LibraryPage] = []
        if showRecent { pages.append(.recent) }
        if showFavorites, games.contains(where: { favorites.contains($0.id) }) { pages.append(.favorites) }
        pages += GamePlatform.allCases.filter { platform in games.contains { $0.platform == platform } }
            .map(LibraryPage.console)
        return pages.isEmpty ? [.recent] : pages
    }

    /// The page to show: the remembered one if it's still there, otherwise the first.
    static func resolve(_ stored: String, pages: [LibraryPage]) -> LibraryPage {
        let page = LibraryPage(rawValue: stored)
        return pages.contains(page) ? page : pages.first ?? .recent
    }

    static func resolve(_ stored: String, games: [Game]) -> LibraryPage {
        resolve(stored, pages: pages(for: games))
    }

    /// The order a page shows its games in; each page remembers its own.
    var sortKey: String { "library.sort.\(rawValue)" }

    func sort(_ defaults: UserDefaults = .standard) -> LibrarySort {
        defaults.string(forKey: sortKey).flatMap(LibrarySort.init(rawValue:)) ?? .recentlyPlayed
    }

    /// This page's games matching `search` (by title; empty matches all), in `sort` order.
    func games(from all: [Game], favorites: Set<UUID> = [], search: String = "",
               sort: LibrarySort = .recentlyPlayed) -> [Game] {
        let query = search.trimmingCharacters(in: .whitespaces)
        return all.filter { game in
            switch self {
            case .recent: break
            case .favorites: if !favorites.contains(game.id) { return false }
            case .console(let platform): if game.platform != platform { return false }
            }
            return query.isEmpty || game.title.localizedStandardContains(query)
        }
        .sorted(by: sort.areInIncreasingOrder)
    }
}

/// Orders for a library page.
enum LibrarySort: String, CaseIterable, Identifiable {
    case title, recentlyPlayed, dateAdded, console

    var id: String { rawValue }

    var title: String {
        switch self {
        case .title: return "Title"
        case .recentlyPlayed: return "Recently Played"
        case .dateAdded: return "Date Added"
        case .console: return "Console"
        }
    }

    func areInIncreasingOrder(_ a: Game, _ b: Game) -> Bool {
        func byTitle() -> Bool { a.title.localizedStandardCompare(b.title) == .orderedAscending }
        switch self {
        case .title:
            return byTitle()
        case .recentlyPlayed:
            let ra = a.lastPlayed ?? a.dateAdded, rb = b.lastPlayed ?? b.dateAdded
            return ra != rb ? ra > rb : byTitle()
        case .dateAdded:
            return a.dateAdded != b.dateAdded ? a.dateAdded > b.dateAdded : byTitle()
        case .console:
            let ia = GamePlatform.allCases.firstIndex(of: a.platform)!, ib = GamePlatform.allCases.firstIndex(of: b.platform)!
            return ia != ib ? ia < ib : byTitle()
        }
    }
}
