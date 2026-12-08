// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import EmuCore
import Foundation

/// Colours for original Game Boy games, chosen in Settings › Display.
/// Game Boy Color games bring their own colours and aren't changed.
enum GBPalette: String, CaseIterable, Identifiable {
    /// The core's own grey.
    case auto
    case peaSoup, pocketSilver, backlight, amber, sepia, berry, ocean, inverted

    static let key = "display.gbPalette"

    var id: String { rawValue }

    static var current: GBPalette {
        GBPalette(rawValue: UserDefaults.standard.string(forKey: key) ?? "") ?? .auto
    }

    var title: String {
        switch self {
        case .auto: return "Auto"
        case .peaSoup: return "Pea Soup"
        case .pocketSilver: return "Pocket Silver"
        case .backlight: return "Backlight"
        case .amber: return "Amber"
        case .sepia: return "Sepia"
        case .berry: return "Berry"
        case .ocean: return "Ocean"
        case .inverted: return "Inverted"
        }
    }

    /// Four 0xRRGGBB colours from lightest to darkest. Auto is the core's grey.
    var colors: [UInt32] {
        switch self {
        case .auto: return [0xFFFFFF, 0xADADAD, 0x525252, 0x000000]
        case .peaSoup: return [0x9BBC0F, 0x8BAC0F, 0x306230, 0x0F380F]
        case .pocketSilver: return [0xC5CBA8, 0x8C926B, 0x4A5138, 0x181818]
        case .backlight: return [0x7EF0D8, 0x3CC0A8, 0x1A7A70, 0x063A3A]
        case .amber: return [0xFFE6A8, 0xE8A848, 0x9A5A20, 0x381A08]
        case .sepia: return [0xF2E4C4, 0xC4A47C, 0x7C5C3C, 0x2C1C10]
        case .berry: return [0xF8E0F0, 0xD484B4, 0x844474, 0x301028]
        case .ocean: return [0xD8F0FF, 0x78B0E0, 0x305890, 0x0C1838]
        case .inverted: return [0x000000, 0x525252, 0xADADAD, 0xFFFFFF]
        }
    }

    /// Hands the colours to a running core (nil colours for Auto: the core's own).
    func apply(to core: OpaquePointer) {
        guard self != .auto else { return emu_set_dmg_palette(core, nil) }
        colors.withUnsafeBufferPointer { emu_set_dmg_palette(core, $0.baseAddress) }
    }

    /// Games made for the Super Game Boy colour themselves in mGBA unless a palette is chosen.
    static func prepareForNewCore() {
        emu_set_sgb_games_as_dmg(current != .auto)
    }

    /// Maps a greyscale value (0 dark … 255 light) to this palette, for previews.
    func color(forShade shade: UInt8) -> UInt32 {
        let index = 3 - min(Int(shade) / 64, 3)
        return colors[index]
    }
}
