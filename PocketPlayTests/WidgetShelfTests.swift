// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import WidgetKit
import XCTest
@testable import PocketPlay

/// The home-screen widget's shelf: the recently played games and their covers.
@MainActor
final class WidgetShelfTests: XCTestCase {
    private var root: URL!

    override func setUpWithError() throws {
        root = FileManager.default.temporaryDirectory.appendingPathComponent("Shelf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: root) }

    private func game(_ title: String, _ platform: GamePlatform, played: TimeInterval?) -> Game {
        Game(id: UUID(), title: title, platform: platform, romFileName: "\(title).rom", dateAdded: Date(),
             lastPlayed: played.map { Date(timeIntervalSince1970: $0) })
    }

    private func cover(_ color: UIColor, at url: URL) throws {
        let image = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 600)).image { context in
            color.setFill(); context.fill(CGRect(x: 0, y: 0, width: 600, height: 600))
        }
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try XCTUnwrap(image.pngData()).write(to: url)
    }

    func testShelfIsTheLastPlayedGamesWithSmallCovers() throws {
        let games = [game("Never", .gb, played: nil), game("Old", .snes, played: 10), game("Newest", .gba, played: 50),
                     game("Mid", .nds, played: 30), game("Older", .gbc, played: 5), game("Oldest", .gb, played: 1)]
        let art = root.appendingPathComponent("Art")
        try cover(.red, at: art.appendingPathComponent("\(games[2].id.uuidString).png"))
        WidgetShelf.update(games: games, artwork: { art.appendingPathComponent("\($0.id.uuidString).png") }, root: root)

        let shelf = WidgetShelf.load(from: root)
        XCTAssertEqual(shelf.map(\.title), ["Newest", "Mid", "Old", "Older"], "newest first, four at most, never-played left out")
        XCTAssertEqual(shelf.map(\.console), ["GBA", "DS", "SNES", "GBC"])
        let coverURL = try XCTUnwrap(WidgetShelf.coverURL(shelf[0], in: root))
        let thumb = try XCTUnwrap(UIImage(contentsOfFile: coverURL.path))
        XCTAssertEqual(max(thumb.size.width, thumb.size.height) * thumb.scale, 300, "covers are shrunk for the widget")
        XCTAssertNil(shelf[1].cover)

        // Playing "Oldest" puts it first; the cover nothing uses any more stays only while used.
        var replayed = games
        replayed[5].lastPlayed = Date(timeIntervalSince1970: 100)
        WidgetShelf.update(games: replayed, artwork: { art.appendingPathComponent("\($0.id.uuidString).png") }, root: root)
        XCTAssertEqual(WidgetShelf.load(from: root).map(\.title), ["Oldest", "Newest", "Mid", "Old"])
        XCTAssertTrue(FileManager.default.fileExists(atPath: coverURL.path))
    }

    func testPlayLinks() {
        let id = UUID()
        XCTAssertEqual(WidgetShelf.gameID(in: WidgetShelf.playURL(id)), id)
        XCTAssertNil(WidgetShelf.gameID(in: URL(string: "pocketplay://other/\(id.uuidString)")!))
        XCTAssertNil(WidgetShelf.gameID(in: URL(fileURLWithPath: "/tmp/\(id.uuidString)")))
    }

    /// The widget drawn at its two sizes, light and dark; set WIDGET_SHOTS to keep the pictures.
    func testWidgetDraws() throws {
        let games = [ShelfGame(id: UUID(), title: "Pokémon Emerald", console: "GBA"),
                     ShelfGame(id: UUID(), title: "Super Metroid", console: "SNES"),
                     ShelfGame(id: UUID(), title: "Pokémon Platinum", console: "DS"),
                     ShelfGame(id: UUID(), title: "Tetris", console: "GB")]
        let entry = ShelfEntry(date: Date(), games: games)
        for (family, size) in [(WidgetFamily.systemSmall, CGSize(width: 170, height: 170)),
                               (.systemMedium, CGSize(width: 364, height: 170))] {
            for scheme in [ColorScheme.light, .dark] {
                let view = ShelfWidgetView(entry: entry, size: family)
                    .environment(\.colorScheme, scheme)
                    .frame(width: size.width, height: size.height)
                    .background(scheme == .dark ? Color.black : Color.white)
                let renderer = ImageRenderer(content: view)
                renderer.scale = 3
                let image = try XCTUnwrap(renderer.uiImage)
                if let folder = ProcessInfo.processInfo.environment["WIDGET_SHOTS"] {
                    try image.pngData()?.write(to: URL(fileURLWithPath: folder)
                        .appendingPathComponent("\(family == .systemSmall ? "small" : "medium")-\(scheme == .dark ? "dark" : "light").png"))
                }
            }
        }
    }
}
