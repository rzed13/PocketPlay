// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What the home-screen widget shows: the most recently played games, kept by
/// the app in the App Group the widget can read. Built into both the app and
/// the widget.
struct ShelfGame: Codable, Equatable, Identifiable {
    var id: UUID
    var title: String
    /// The console's short name ("GBA", "DS").
    var console: String
    var lastPlayed: Date?
    /// The cover's file name in the shelf folder, when it has one.
    var cover: String?
}

enum WidgetShelf {
    static let appGroup = "group.com.pocketplayw5k99ft74j.app"
    /// The app's links: pocketplay://play/<game id> opens and starts a game.
    static let scheme = "pocketplay"
    static let size = 4

    static func folder(in root: URL? = nil) -> URL? {
        let base = root ?? FileManager.default.containerURL(forSecurityApplicationGroupIdentifier: appGroup)
        return base?.appendingPathComponent("Widget", isDirectory: true)
    }

    static func playURL(_ id: UUID) -> URL { URL(string: "\(scheme)://play/\(id.uuidString)")! }

    /// The game a pocketplay:// link starts, if it is one.
    static func gameID(in url: URL) -> UUID? {
        guard url.scheme == scheme, url.host == "play" else { return nil }
        return UUID(uuidString: url.lastPathComponent)
    }

    static func load(from root: URL? = nil) -> [ShelfGame] {
        guard let folder = folder(in: root),
              let data = try? Data(contentsOf: folder.appendingPathComponent("recent.json")) else { return [] }
        return (try? JSONDecoder().decode([ShelfGame].self, from: data)) ?? []
    }

    static func coverURL(_ game: ShelfGame, in root: URL? = nil) -> URL? {
        guard let cover = game.cover else { return nil }
        return folder(in: root)?.appendingPathComponent(cover)
    }
}
