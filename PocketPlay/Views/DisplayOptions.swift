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

/// An old-TV look over the picture: dark lines between rows, or a whole CRT
/// (rows, a red/green/blue phosphor mask, a gently curved glass and darker corners).
enum TVEffect: String, CaseIterable, Identifiable {
    case none, scanlines, crt
    var id: String { rawValue }
    var title: String {
        switch self {
        case .none: return "None"
        case .scanlines: return "Scanlines"
        case .crt: return "CRT"
        }
    }
}

/// Where the picture sits when it's smaller than the space for it.
enum ScreenPosition: String, CaseIterable, Identifiable {
    case top, center, bottom
    var id: String { rawValue }
    var title: String { self == .center ? "Centre" : rawValue.capitalized }
}

/// How the picture is fitted into its space: the same for every console.
struct ScreenFit: Equatable {
    /// Share of the space the picture may use, 0.5...1.
    var size: CGFloat = 1
    var position: ScreenPosition = .center
    /// Whole multiples of the game's pixels only, so each is exactly as big as the next.
    var integer = false

    static let sizeKey = "display.screenSize"
    static let positionKey = "display.screenPosition"
    static let integerKey = "display.integerScaling"
    static let sizes: ClosedRange<Double> = 0.5...1

    static func current(_ defaults: UserDefaults = .standard) -> ScreenFit {
        let stored = defaults.object(forKey: sizeKey) as? Double ?? 1
        return ScreenFit(size: CGFloat(min(max(stored, sizes.lowerBound), sizes.upperBound)),
                         position: defaults.string(forKey: positionKey).flatMap(ScreenPosition.init(rawValue:)) ?? .center,
                         integer: defaults.bool(forKey: integerKey))
    }

    /// The picture's frame in `bounds` for a picture `shown` points big (at 1×).
    /// `snapSmall` keeps the old rule: small pictures snap to whole pixels when that costs little.
    func frame(for shown: CGSize, in bounds: CGRect, displayScale: CGFloat, snapSmall: Bool) -> CGRect {
        guard shown.width > 0, shown.height > 0 else { return .zero }
        let room = CGSize(width: bounds.width * size, height: bounds.height * size)
        let fitScale = min(room.width / shown.width, room.height / shown.height)
        let devicePixels = fitScale * displayScale
        let integerScale = floor(devicePixels) / displayScale
        let scale: CGFloat
        if integer, integerScale * displayScale >= 1 {
            scale = integerScale
        } else if snapSmall, devicePixels < 4, integerScale >= 1, integerScale / fitScale > 0.85 {
            scale = integerScale
        } else {
            scale = fitScale
        }
        let picture = CGSize(width: shown.width * scale, height: shown.height * scale)
        let x = bounds.minX + (bounds.width - picture.width) / 2
        let spare = bounds.height - picture.height
        let y: CGFloat
        switch position {
        case .top: y = bounds.minY
        case .center: y = bounds.minY + spare / 2
        case .bottom: y = bounds.minY + spare
        }
        return CGRect(x: x.rounded(), y: y.rounded(), width: picture.width, height: picture.height)
    }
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
    /// The Game Boy family's scaling (sharp or smooth); the screen effect stays shared.
    static let gbScaling = "display.gb.scaling"

    /// The TV effect for a console's page of settings (the Game Boy family shares one).
    static func tvEffectKey(_ platform: GamePlatform) -> String {
        "display.\(platform.isGameBoy || platform == .gba ? "gb" : platform.rawValue).tvEffect"
    }

    static func tvEffect(for platform: GamePlatform, _ defaults: UserDefaults = .standard) -> TVEffect {
        if let stored = defaults.string(forKey: tvEffectKey(platform)).flatMap(TVEffect.init(rawValue:)) { return stored }
        // Before 0.7.0 the SNES had a Scanlines switch.
        return platform == .snes && defaults.bool(forKey: snesScanlines) ? .scanlines : .none
    }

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
    /// The CRT look; it brings its own scanlines.
    var crt = false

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
         scanlines: Bool = false, smooth: Bool = false, crt: Bool = false) {
        self.lcdGrid = lcdGrid
        self.colorCorrection = colorCorrection
        self.ghosting = ghosting
        self.scanlines = scanlines
        self.smooth = smooth
        self.crt = crt
    }

    /// With `effect` laid over it.
    func with(_ effect: TVEffect) -> DisplayOptions {
        var copy = self
        copy.scanlines = effect == .scanlines
        copy.crt = effect == .crt
        return copy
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
        return settings(for: platform, defaults).with(DisplaySettings.tvEffect(for: platform, defaults))
    }

    private static func settings(for platform: GamePlatform, _ defaults: UserDefaults) -> DisplayOptions {
        switch platform {
        case .gb, .gbc, .gba:
            let filter = defaults.string(forKey: ScreenFilter.key).flatMap(ScreenFilter.init(rawValue:)) ?? .none
            var options = DisplayOptions(filter: filter, platform: platform)
            options.smooth = DisplaySettings.scaling(DisplaySettings.gbScaling, defaults) == .smooth
            return options
        case .snes:
            return DisplayOptions(smooth: DisplaySettings.scaling(DisplaySettings.snesScaling, defaults) == .smooth)
        case .nds:
            return DisplayOptions(lcdGrid: defaults.bool(forKey: DisplaySettings.ndsLCDGrid),
                                  smooth: DisplaySettings.scaling(DisplaySettings.ndsScaling, defaults) == .smooth)
        case .n3ds:
            return DisplayOptions(smooth: DisplaySettings.scaling(DisplaySettings.n3dsScaling, defaults) == .smooth)
        }
    }
}
