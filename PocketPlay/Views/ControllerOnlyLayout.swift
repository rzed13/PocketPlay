// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Settings › Controllers › "Hide Touch Controls When a Controller Is Connected".
enum HideTouchControlsSetting {
    static let key = "controllers.hideTouchControls"
    static func isOn(_ store: UserDefaults = .standard) -> Bool { store.object(forKey: key) as? Bool ?? true }
}

extension SkinLayout {
    /// The gap between the DS and 3DS screens when they fill the display.
    static let controllerOnlyScreenGap: CGFloat = 6
    /// The small see-through Menu key in the corner.
    static let controllerOnlyMenuSide: CGFloat = 36

    /// A game controller is connected: no skin, the game as large as fits in the safe area at
    /// its own shape (the DS and 3DS screens stacked upright, side by side on its side, the
    /// touch screen still taking touches), and a small Menu key in the top-left corner.
    static func controllerOnly(size: CGSize, insets: UIEdgeInsets, platform: GamePlatform) -> SkinLayout {
        var layout = SkinLayout()
        layout.size = size
        layout.controllerOnly = true
        layout.mode = size.width > size.height ? .landscape : .portrait
        layout.hasTouchScreen = platform.hasTouchScreen
        layout.touchArea = platform.touchScreenArea
        layout.touchPixels = platform.touchScreenSize
        layout.hasShoulders = platform.hasShoulders
        layout.hasFaceDiamond = platform.hasFourFaceButtons
        let safe = CGRect(x: insets.left, y: insets.top, width: size.width - insets.left - insets.right,
                          height: size.height - insets.top - insets.bottom)
        if platform.hasTouchScreen {
            let topAspect = topScreenAspect(threeDS: platform == .n3ds), lowerAspect: CGFloat = 4.0 / 3.0
            let gap = controllerOnlyScreenGap
            if layout.mode == .landscape {
                let s = min(safe.height, (safe.width - gap) / (topAspect + lowerAspect))
                let total = s * (topAspect + lowerAspect) + gap
                let x0 = safe.midX - total / 2, y0 = safe.midY - s / 2
                layout.upperScreen = CGRect(x: x0, y: y0, width: s * topAspect, height: s)
                layout.lowerScreen = CGRect(x: layout.upperScreen.maxX + gap, y: y0, width: s * lowerAspect, height: s)
            } else {
                let s = min((safe.height - gap) / 2, safe.width / topAspect)
                let y0 = safe.midY - (2 * s + gap) / 2
                layout.upperScreen = CGRect(x: safe.midX - s * topAspect / 2, y: y0, width: s * topAspect, height: s)
                layout.lowerScreen = CGRect(x: safe.midX - s * lowerAspect / 2, y: layout.upperScreen.maxY + gap,
                                            width: s * lowerAspect, height: s)
            }
            layout.upperBezel = layout.upperScreen
            layout.lowerBezel = layout.lowerScreen
            layout.screen = layout.upperScreen.union(layout.lowerScreen)
        } else {
            layout.screen = fit(DisplaySettings.aspect(for: platform), in: safe)
        }
        layout.bezel = layout.screen
        layout.blackBezel = true
        // The first corner clear of the game; failing that the top left, which is never on
        // the touch screen.
        let side = controllerOnlyMenuSide
        let x0 = max(insets.left, 12), x1 = size.width - max(insets.right, 12) - side
        let y0 = max(insets.top, 12), y1 = size.height - max(insets.bottom, 12) - side
        let corners = [CGPoint(x: x0, y: y0), CGPoint(x: x1, y: y0), CGPoint(x: x0, y: y1), CGPoint(x: x1, y: y1)]
            .map { CGRect(origin: $0, size: CGSize(width: side, height: side)) }
        let game = layout.lowerScreen.isEmpty ? [layout.screen] : [layout.upperScreen, layout.lowerScreen]
        layout.menu = corners.first { c in !game.contains { $0.insetBy(dx: -4, dy: -4).intersects(c) } } ?? corners[0]
        return layout
    }
}
