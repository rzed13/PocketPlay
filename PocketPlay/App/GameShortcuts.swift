// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AppIntents
import Combine
import Foundation

/// A game asked for by Shortcuts or Siri; the library opens it.
@MainActor
final class ShortcutLaunch: ObservableObject {
    static let shared = ShortcutLaunch()
    @Published var pending: UUID?
}

/// The game list as Shortcuts sees it: read from the library's own file, so it
/// works before the library screen has loaded.
enum ShortcutGames {
    static func load(from root: URL? = nil) -> [Game] {
        let folder = root ?? FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Library", isDirectory: true)
        guard let data = try? Data(contentsOf: folder.appendingPathComponent("library.json")),
              let games = try? JSONDecoder().decode([Game].self, from: data) else { return [] }
        return games
    }

    /// Most recently played first, as the All page shows them by default.
    static func recent(_ games: [Game]) -> [Game] {
        games.sorted(by: LibrarySort.recentlyPlayed.areInIncreasingOrder)
    }

    /// The game to carry on with: the last one played.
    static func lastPlayed(_ games: [Game]) -> Game? {
        games.filter { $0.lastPlayed != nil }.max { $0.lastPlayed! < $1.lastPlayed! }
    }
}

struct GameEntity: AppEntity, Identifiable {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Game"
    static let defaultQuery = GameQuery()

    let id: UUID
    let title: String
    let console: String

    init(_ game: Game) {
        id = game.id
        title = game.title
        console = game.platform.displayName
    }

    var displayRepresentation: DisplayRepresentation {
        DisplayRepresentation(title: "\(title)", subtitle: "\(console)")
    }
}

struct GameQuery: EntityStringQuery {
    func entities(for identifiers: [UUID]) async throws -> [GameEntity] {
        ShortcutGames.load().filter { identifiers.contains($0.id) }.map(GameEntity.init)
    }

    func entities(matching string: String) async throws -> [GameEntity] {
        ShortcutGames.recent(ShortcutGames.load()).filter { $0.title.localizedStandardContains(string) }.map(GameEntity.init)
    }

    func suggestedEntities() async throws -> [GameEntity] {
        ShortcutGames.recent(ShortcutGames.load()).map(GameEntity.init)
    }
}

/// Opens PocketPlay and starts a game.
struct PlayGameIntent: AppIntent {
    static let title: LocalizedStringResource = "Play Game"
    static let description = IntentDescription("Opens PocketPlay and starts the game you choose.")
    static let openAppWhenRun = true

    @Parameter(title: "Game")
    var game: GameEntity

    init() {}
    init(game: GameEntity) { self.game = game }

    @MainActor
    func perform() async throws -> some IntentResult {
        ShortcutLaunch.shared.pending = game.id
        return .result()
    }
}

/// Opens PocketPlay and carries on with the game played last.
struct ContinuePlayingIntent: AppIntent {
    static let title: LocalizedStringResource = "Continue Playing"
    static let description = IntentDescription("Opens PocketPlay and starts the game you played last.")
    static let openAppWhenRun = true

    @MainActor
    func perform() async throws -> some IntentResult {
        if let game = ShortcutGames.lastPlayed(ShortcutGames.load()) {
            ShortcutLaunch.shared.pending = game.id
        }
        return .result()
    }
}

struct PocketPlayShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: ContinuePlayingIntent(),
                    phrases: ["Continue playing in \(.applicationName)", "Resume my game in \(.applicationName)"],
                    shortTitle: "Continue Playing", systemImageName: "play.fill")
        AppShortcut(intent: PlayGameIntent(),
                    phrases: ["Play a game in \(.applicationName)"],
                    shortTitle: "Play Game", systemImageName: "gamecontroller.fill")
    }
}
