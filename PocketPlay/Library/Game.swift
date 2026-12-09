// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation
import UniformTypeIdentifiers

enum GamePlatform: String, Codable, CaseIterable {
    case gb, gbc, gba, snes, nds, n3ds

    var displayName: String {
        switch self {
        case .gb: return "GB"
        case .gbc: return "GBC"
        case .gba: return "GBA"
        case .snes: return "SNES"
        case .nds: return "DS"
        case .n3ds: return "3DS"
        }
    }

    /// The picture's width over its height: 10:9 for the Game Boys, 3:2 for
    /// GBA, 8:7 for SNES (its square pixels, 256x224), 2:3 for the DS's
    /// two 256x192 screens, one above the other, and 5:6 for the 3DS's 400x240
    /// screen above its 320x240 one.
    var screenAspect: CGFloat {
        switch self {
        case .gb, .gbc: return 10.0 / 9.0
        case .gba: return 3.0 / 2.0
        case .snes: return 8.0 / 7.0
        case .nds: return 2.0 / 3.0
        case .n3ds: return 5.0 / 6.0
        }
    }

    /// GB or GBC (a GBC game can also be run as a GB game, and the other way round).
    var isGameBoy: Bool { self == .gb || self == .gbc }

    /// Has X and Y as well as A and B.
    var hasFourFaceButtons: Bool { self == .snes || self == .nds || self == .n3ds }

    /// Has L and R.
    var hasShoulders: Bool { self == .gba || self == .snes || self == .nds || self == .n3ds }

    /// The lower half of the picture is a touch screen.
    var hasTouchScreen: Bool { self == .nds || self == .n3ds }

    /// Has an analog circle pad above the d-pad.
    var hasCirclePad: Bool { self == .n3ds }

    /// The touch screen's size in its own pixels, and where it sits in the
    /// picture (as fractions of the picture's width and height).
    var touchScreenSize: CGSize {
        self == .n3ds ? CGSize(width: 320, height: 240) : CGSize(width: 256, height: 192)
    }
    var touchScreenArea: CGRect {
        switch self {
        case .n3ds: return CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.5)   // 320 of 400 wide, centred
        default: return CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
        }
    }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "gb": self = .gb
        case "gbc", "cgb": self = .gbc
        case "gba", "agb": self = .gba
        case "sfc", "smc": self = .snes
        case "nds": self = .nds
        case "3ds", "cci", "cxi", "cia", "3dsx": self = .n3ds
        default: return nil
        }
    }
}

extension GamePlatform {
    /// Reads the game file itself rather than trusting its extension:
    /// 3DS, DS, GBA, SNES or Game Boy, then the colour flag in the Game Boy header (0x143).
    static func detect(romURL: URL) -> GamePlatform? {
        switch emu_detect_platform(romURL.path) {
        case EmuPlatformGBA:
            return .gba
        case EmuPlatformSNES:
            return .snes
        case EmuPlatformNDS:
            return .nds
        case EmuPlatform3DS:
            return .n3ds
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
    /// The game file's name as the player knows it (shown in the Files app). Unique in the library.
    var romFileName: String
    var dateAdded: Date
    var lastPlayed: Date?
    /// SHA-1 of the game file: what the game is known by, on this device and
    /// in sync. Its files are stored under it. Nil only for a game from an
    /// earlier build that hasn't moved to the new storage yet.
    var sha1: String? = nil
}

extension UTType {
    // Declared in Info.plist under UTImportedTypeDeclarations.
    static let gbROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gb-rom")
    static let gbcROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gbc-rom")
    static let gbaROM = UTType(importedAs: "com.pocketplayw5k99ft74j.gba-rom")
    static let snesROM = UTType(importedAs: "com.pocketplayw5k99ft74j.snes-rom")
    static let ndsROM = UTType(importedAs: "com.pocketplayw5k99ft74j.nds-rom")
    static let n3dsROM = UTType(importedAs: "com.pocketplayw5k99ft74j.3ds-rom")

    static let gameFiles: [UTType] = [.gbROM, .gbcROM, .gbaROM, .snesROM, .ndsROM, .n3dsROM]
    /// What the import button takes: game files, folders and archives.
    static let importable: [UTType] = gameFiles + [.folder, .zip] + [UTType(filenameExtension: "7z")].compactMap { $0 }
}
