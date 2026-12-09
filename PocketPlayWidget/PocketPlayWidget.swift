// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import WidgetKit
#if POCKETPLAY_TESTS
@testable import PocketPlay   // ShelfGame and WidgetShelf, in the app when built into the tests
#endif

/// Continue Playing: the last game played, with its cover; tap to play it.
/// The medium size lists the few games played before it too.
struct ShelfEntry: TimelineEntry {
    let date: Date
    let games: [ShelfGame]
}

struct ShelfProvider: TimelineProvider {
    func placeholder(in context: Context) -> ShelfEntry {
        ShelfEntry(date: Date(), games: [ShelfGame(id: UUID(), title: "Your game", console: "GBA")])
    }

    func getSnapshot(in context: Context, completion: @escaping (ShelfEntry) -> Void) {
        let games = WidgetShelf.load()
        completion(games.isEmpty ? placeholder(in: context) : ShelfEntry(date: Date(), games: games))
    }

    /// The app asks for a new timeline whenever a game is played.
    func getTimeline(in context: Context, completion: @escaping (Timeline<ShelfEntry>) -> Void) {
        completion(Timeline(entries: [ShelfEntry(date: Date(), games: WidgetShelf.load())], policy: .never))
    }
}

struct ContinuePlayingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ContinuePlaying", provider: ShelfProvider()) { entry in
            ShelfWidgetView(entry: entry)
        }
        .configurationDisplayName("Continue Playing")
        .description("The game you played last, one tap away.")
        .supportedFamilies([.systemSmall, .systemMedium])
    }
}

struct ShelfWidgetView: View {
    let entry: ShelfEntry
    /// The size to draw, outside a widget (the tests); in one, the system's.
    var size: WidgetFamily?
    @Environment(\.widgetFamily) private var systemFamily
    private var family: WidgetFamily { size ?? systemFamily }

    var body: some View {
        Group {
            if let last = entry.games.first {
                if family == .systemMedium {
                    medium(last)
                } else {
                    small(last)
                }
            } else {
                VStack(spacing: 6) {
                    Image(systemName: "gamecontroller.fill").font(.title)
                    Text("Play a game and it shows here.").font(.caption).multilineTextAlignment(.center)
                }
                .foregroundColor(.secondary)
            }
        }
        .widgetBackground()
    }

    private func small(_ game: ShelfGame) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            Cover(game: game).frame(maxWidth: .infinity, maxHeight: .infinity)
            Text(game.title).font(.caption.weight(.semibold)).lineLimit(1)
            Text("Continue · \(game.console)").font(.caption2).foregroundColor(.secondary)
        }
        .widgetURL(WidgetShelf.playURL(game.id))
    }

    private func medium(_ last: ShelfGame) -> some View {
        HStack(spacing: 12) {
            Link(destination: WidgetShelf.playURL(last.id)) {
                VStack(alignment: .leading, spacing: 4) {
                    Cover(game: last).frame(maxHeight: .infinity)
                    Text(last.title).font(.caption.weight(.semibold)).lineLimit(1)
                }
                .foregroundColor(.primary)
            }
            .frame(maxWidth: .infinity)
            VStack(alignment: .leading, spacing: 6) {
                Text("Continue Playing").font(.caption2.weight(.semibold)).foregroundColor(.secondary)
                ForEach(entry.games.dropFirst().prefix(3)) { game in
                    Link(destination: WidgetShelf.playURL(game.id)) {
                        HStack(spacing: 8) {
                            Cover(game: game).frame(width: 30, height: 30)
                            VStack(alignment: .leading, spacing: 0) {
                                Text(game.title).font(.caption).lineLimit(1)
                                Text(game.console).font(.caption2).foregroundColor(.secondary)
                            }
                        }
                        .foregroundColor(.primary)
                    }
                }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
}

/// A game's cover, or its console's name on a tile when it has none.
struct Cover: View {
    let game: ShelfGame

    var body: some View {
        if let url = WidgetShelf.coverURL(game), let image = UIImage(contentsOfFile: url.path) {
            Image(uiImage: image).resizable().aspectRatio(contentMode: .fit)
                .clipShape(RoundedRectangle(cornerRadius: 6))
        } else {
            RoundedRectangle(cornerRadius: 6).fill(Color.accentColor.opacity(0.25))
                .overlay(Text(game.console).font(.caption.weight(.bold)).lineLimit(1)
                            .minimumScaleFactor(0.5).padding(2).foregroundColor(.accentColor))
                .aspectRatio(1, contentMode: .fit)
        }
    }
}

private extension View {
    /// iOS 17 draws a widget's background itself; earlier systems need it in the view.
    @ViewBuilder func widgetBackground() -> some View {
        if #available(iOS 17.0, *) {
            containerBackground(.fill.tertiary, for: .widget)
        } else {
            padding().background(Color(.systemBackground))
        }
    }
}
