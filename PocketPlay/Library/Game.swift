// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import EmuCore
import Foundation
import UniformTypeIdentifiers

enum GamePlatform: String, Codable, CaseIterable {
    case gb, gbc, gba

    var displayName: String {
        switch self {
        case .gb: return "GB"
        case .gbc: return "GBC"
        case .gba: return "GBA"
        }
    }

    init?(fileExtension: String) {
        switch fileExtension.lowercased() {
        case "gb": self = .gb
        case "gbc", "cgb": self = .gbc
        case "gba", "agb": self = .gba
        default: return nil
        }
    }
}

extension GamePlatform {
    /// Reads the game file itself rather than trusting its extension:
    /// GBA or Game Boy, then the colour flag in the Game Boy header (0x143).
    static func detect(romURL: URL) -> GamePlatform? {
        switch emu_detect_platform(romURL.path) {
        case EmuPlatformGBA:
            return .gba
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

    static let gameFiles: [UTType] = [.gbROM, .gbcROM, .gbaROM]
}
