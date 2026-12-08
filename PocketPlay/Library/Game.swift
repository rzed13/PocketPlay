// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation
import UniformTypeIdentifiers

enum GamePlatform: String, Codable, CaseIterable {
    case gb, gbc, gba, snes

    var displayName: String {
        switch self {
        case .gb: return "GB"
        case .gbc: return "GBC"
        case .gba: return "GBA"
        case .snes: return "SNES"
        }
    }

    /// The picture's width over its height: 10:9 for the Game Boys, 3:2 for
    /// GBA, 8:7 for SNES (its square pixels, 256x224).
    var screenAspect: CGFloat {
        switch self {
        case .gb, .gbc: return 10.0 / 9.0
        case .gba: return 3.0 / 2.0
        case .snes: return 8.0 / 7.0
        }
    }

    /// Has X and Y as well as A and B.
    var hasFourFaceButtons: Bool { self == .snes }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "gb": self = .gb
        case "gbc", "cgb": self = .gbc
        case "gba", "agb": self = .gba
        case "sfc", "smc": self = .snes
        default: return nil
        }
    }
}

extension GamePlatform {
    /// Reads the game file itself rather than trusting its extension:
    /// GBA, SNES or Game Boy, then the colour flag in the Game Boy header (0x143).
    static func detect(romURL: URL) -> GamePlatform? {
        switch emu_detect_platform(romURL.path) {
        case EmuPlatformGBA:
            return .gba
        case EmuPlatformSNES:
            return .snes
        case EmuPlatformGB:
            guard let handle = try? FileHandle(forReadingFrom: romURL) else { return .gb }
            defer { try? handle.close() }
            try? handle.seek(toOffset: 0x143)
            let flag = (try? handle.read(upToCount: 1))?.first ?? 0
            return flag & 0x80 != 0 ? .gbc : .gb
        default:
            return nil
        }
    }
}

struct Game: Identifiable, Codable, Hashable {
    let id: UUID
    var title: String
    var platform: GamePlatform
    /// File name inside the library's ROM folder.
    var romFileName: String
    var dateAdded: Date
    var lastPlayed: Date?
}

extension UTType {
    // Declared in Info.plist under UTImportedTypeDeclarations.
    static let gbROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gb-rom")
    static let gbcROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gbc-rom")
    static let gbaROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gba-rom")
    static let snesROM = UTType(importedAs: "com.pocketplayw5k99ft74j.snes-rom")

    static let gameFiles: [UTType] = [.gbROM, .gbcROM, .gbaROM, .snesROM]
}
