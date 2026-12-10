// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A screen effect chosen for one game, in place of Settings › Display.
enum GameScreenEffect: String, Codable, CaseIterable, Identifiable {
    case plain, smooth, lcdGrid, scanlines, colorCorrection, crt

    var id: String { rawValue }

    var title: String {
        switch self {
        case .plain: return "None"
        case .smooth: return "Smooth"
        case .lcdGrid: return "LCD Grid"
        case .scanlines: return "Scanlines"
        case .colorCorrection: return "Color Correction"
        case .crt: return "CRT"
        }
    }

    static func choices(for platform: GamePlatform) -> [GameScreenEffect] {
        switch platform {
        case .gb, .gbc, .gba: return [.plain, .lcdGrid, .colorCorrection, .smooth, .scanlines, .crt]
        case .snes: return [.plain, .scanlines, .crt, .smooth]
        case .nds: return [.plain, .lcdGrid, .smooth, .scanlines, .crt]
        case .n3ds: return [.plain, .smooth, .scanlines, .crt]
        }
    }

    var options: DisplayOptions {
        switch self {
        case .plain: return .plain
        case .smooth: return DisplayOptions(smooth: true)
        case .lcdGrid: return DisplayOptions(lcdGrid: true, ghosting: true)
        case .scanlines: return DisplayOptions(scanlines: true)
        case .colorCorrection: return DisplayOptions(colorCorrection: true)
        case .crt: return DisplayOptions(crt: true)
        }
    }
}

/// One game's own settings. Nil means "as in Settings".
struct GameSettings: Codable, Equatable {
    var core: String?
    var screenEffect: GameScreenEffect?
    /// Speed the game starts at: 1, 2 or 4.
    var speed: Int?
    var skinColor: String?
    /// 0...1.
    var volume: Double?

    var isDefault: Bool { self == GameSettings() }
}

/// A ROM patch kept for a game: its file is in the game's Patches folder.
struct GamePatch: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    /// "ips", "bps" or "ups".
    var format: String
    var enabled = true
    /// Play the patched game with its own battery save rather than the game's.
    var separateSave = false

    var fileName: String { "\(id.uuidString).\(format)" }
    var saveFileName: String { "\(id.uuidString).sav" }
}

/// Everything about a game that isn't its file, save or states: favorite,
/// settings and patches. Kept beside its states (game.json and Patches/) and
/// synced as one record.
struct GameExtras: Codable, Equatable {
    var favorite = false
    var settings = GameSettings()
    var patches: [GamePatch] = []

    static let fileName = "game.json"
    static let patchesFolder = "Patches"

    var isEmpty: Bool { !favorite && settings.isDefault && patches.isEmpty }

    /// The patches applied when the game starts, in order.
    var activePatches: [GamePatch] { patches.filter(\.enabled) }

    /// The patch whose own save is used, if any (the first enabled one that asks).
    var separateSavePatch: GamePatch? { activePatches.first(where: \.separateSave) }

    static func url(in statesFolder: URL) -> URL { statesFolder.appendingPathComponent(fileName) }

    static func patchesURL(in statesFolder: URL) -> URL {
        statesFolder.appendingPathComponent(patchesFolder, isDirectory: true)
    }

    static func load(from statesFolder: URL) -> GameExtras {
        (try? Data(contentsOf: url(in: statesFolder))).flatMap { try? JSONDecoder().decode(GameExtras.self, from: $0) }
            ?? GameExtras()
    }

    /// Written only when something is set, so a plain game has no record to sync.
    /// Once written, clearing everything writes the cleared extras rather than
    /// deleting the file: sync would take a missing file for one not downloaded
    /// yet and bring the old one back (an unfavorited game starred again).
    func save(to statesFolder: URL) {
        let fm = FileManager.default
        let url = Self.url(in: statesFolder)
        if isEmpty && !fm.fileExists(atPath: url.path) { return }
        try? fm.createDirectory(at: statesFolder, withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        // Unchanged: left alone, so its date (and sync) doesn't move.
        if let data = try? encoder.encode(self), (try? Data(contentsOf: url)) != data {
            try? data.write(to: url, options: .atomic)
        }
    }
}
