// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// How game pixels are scaled up: kept square and crisp, or blended smoothly.
enum DisplayScaling: String, CaseIterable, Identifiable {
    case sharp, smooth
    var id: String { rawValue }
    var title: String { self == .sharp ? "Sharp" : "Smooth" }
}

/// The SNES picture's shape: its square pixels (8:7), or stretched as a TV showed it (4:3).
enum SNESAspect: String, CaseIterable, Identifiable {
    case pixelPerfect, tv
    var id: String { rawValue }
    var title: String { self == .pixelPerfect ? "8:7 Pixel Perfect" : "4:3 TV" }
    var ratio: CGFloat { self == .pixelPerfect ? 8.0 / 7.0 : 4.0 / 3.0 }
}

/// Settings › Display: each console's own choices, kept in UserDefaults. The Game Boy
/// family shares one screen effect (`ScreenFilter`); every default draws the game
/// exactly as before these settings existed.
enum DisplaySettings {
    static let snesScanlines = "display.snes.scanlines"
    static let snesScaling = "display.snes.scaling"
    static let snesAspect = "display.snes.aspect"
    static let ndsScaling = "display.nds.scaling"
    static let ndsLCDGrid = "display.nds.lcdGrid"
    static let n3dsScaling = "display.n3ds.scaling"
    static let n3dsResolution = "display.n3ds.resolution"

    /// The 3DS drawing resolutions offered, times the console's own.
    static let n3dsResolutions = [1, 2, 3]

    static func scaling(_ key: String, _ defaults: UserDefaults) -> DisplayScaling {
        defaults.string(forKey: key).flatMap(DisplayScaling.init(rawValue:)) ?? .sharp
    }

    static func snesAspect(_ defaults: UserDefaults = .standard) -> SNESAspect {
        defaults.string(forKey: snesAspect).flatMap(SNESAspect.init(rawValue:)) ?? .pixelPerfect
    }

    /// The picture's shape on screen: the console's own, but for a SNES set to 4:3.
    static func aspect(for platform: GamePlatform, defaults: UserDefaults = .standard) -> CGFloat {
        platform == .snes ? snesAspect(defaults).ratio : platform.screenAspect
    }

    /// The 3DS resolution for the next game opened, 1 when unset.
    static func resolution(_ defaults: UserDefaults = .standard) -> Int {
        let value = defaults.integer(forKey: n3dsResolution)
        return n3dsResolutions.contains(value) ? value : 1
    }
}

/// The effects drawn over one console's picture, as the renderer applies them.
struct DisplayOptions: Equatable {
    var lcdGrid = false
    var colorCorrection = false
    /// A little of the previous frame mixed in: the slow LCDs of the Game Boy family.
    var ghosting = false
    var scanlines = false
    var smooth = false

    /// No effects: the picture exactly as the game draws it.
    static let plain = DisplayOptions()

    /// The Game Boy family's shared effect; other consoles ignore it.
    init(filter: ScreenFilter, platform: GamePlatform) {
        guard ScreenFilter.applies(to: platform) else { return }
        lcdGrid = filter.lcdGrid
        colorCorrection = filter.colorCorrection
        ghosting = filter.lcdGrid
    }

    init(lcdGrid: Bool = false, colorCorrection: Bool = false, ghosting: Bool = false,
         scanlines: Bool = false, smooth: Bool = false) {
        self.lcdGrid = lcdGrid
        self.colorCorrection = colorCorrection
        self.ghosting = ghosting
        self.scanlines = scanlines
        self.smooth = smooth
    }

    /// The game on screen's own screen effect (its settings), for its console.
    static var gameOverride: (options: DisplayOptions, platform: GamePlatform)? {
        didSet { NotificationCenter.default.post(name: UserDefaults.didChangeNotification, object: nil) }
    }

    /// What Settings › Display asks for on `platform` (or the game on screen's own choice).
    static func current(for platform: GamePlatform, defaults: UserDefaults = .standard) -> DisplayOptions {
        if defaults === UserDefaults.standard, let override = gameOverride,
           override.platform == platform || (override.platform.isGameBoy && platform.isGameBoy) {
            return override.options
        }
        switch platform {
        case .gb, .gbc, .gba:
            let filter = defaults.string(forKey: ScreenFilter.key).flatMap(ScreenFilter.init(rawValue:)) ?? .none
            return DisplayOptions(filter: filter, platform: platform)
        case .snes:
            return DisplayOptions(scanlines: defaults.bool(forKey: DisplaySettings.snesScanlines),
                                  smooth: DisplaySettings.scaling(DisplaySettings.snesScaling, defaults) == .smooth)
        case .nds:
            return DisplayOptions(lcdGrid: defaults.bool(forKey: DisplaySettings.ndsLCDGrid),
                                  smooth: DisplaySettings.scaling(DisplaySettings.ndsScaling, defaults) == .smooth)
        case .n3ds:
            return DisplayOptions(smooth: DisplaySettings.scaling(DisplaySettings.n3dsScaling, defaults) == .smooth)
        }
    }
}
