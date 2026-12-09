// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit
import WidgetKit

/// Keeps the widget's shelf (WidgetShelf) up to date: the recently played
/// games and small copies of their covers, written when a game is played or
/// its art or name changes.
extension WidgetShelf {
    /// Games, newest first, as the widget shows them.
    static func shelf(from games: [Game]) -> [ShelfGame] {
        games.filter { $0.lastPlayed != nil }
            .sorted { $0.lastPlayed! > $1.lastPlayed! }
            .prefix(size)
            .map { ShelfGame(id: $0.id, title: $0.title, console: $0.platform.displayName, lastPlayed: $0.lastPlayed) }
    }

    /// Writes the shelf and its covers, and asks the widget to redraw if anything changed.
    /// `artwork` gives each game's cover file; a cover is copied again when that file changes.
    static func update(games: [Game], artwork: (Game) -> URL, root: URL? = nil) {
        guard let folder = folder(in: root) else { return }
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var shelf = shelf(from: games)
        for index in shelf.indices {
            guard let game = games.first(where: { $0.id == shelf[index].id }) else { continue }
            let source = artwork(game)
            guard let changed = (try? source.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
            else { continue }
            let name = "\(game.id.uuidString)-\(Int(changed.timeIntervalSince1970)).png"
            let url = folder.appendingPathComponent(name)
            if !FileManager.default.fileExists(atPath: url.path) {
                guard let image = UIImage(contentsOfFile: source.path), let data = thumbnail(image)?.pngData() else { continue }
                try? data.write(to: url, options: .atomic)
            }
            shelf[index].cover = name
        }
        guard shelf != load(from: root) else { return }
        if let data = try? JSONEncoder().encode(shelf) {
            try? data.write(to: folder.appendingPathComponent("recent.json"), options: .atomic)
        }
        // Covers no game on the shelf uses any more.
        let kept = Set(shelf.compactMap(\.cover) + ["recent.json"])
        for file in (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] where !kept.contains(file) {
            try? FileManager.default.removeItem(at: folder.appendingPathComponent(file))
        }
        if root == nil { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// At most 300 points on the long side: widgets have a small memory budget.
    static func thumbnail(_ image: UIImage) -> UIImage? {
        let longest = max(image.size.width, image.size.height)
        guard longest > 0 else { return nil }
        let scale = min(1, 300 / longest)
        let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in image.draw(in: CGRect(origin: .zero, size: size)) }
    }
}
