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
    /// The room a game may fill with no skin round it (a controller connected, or full screen):
    /// the whole display, centred, but for an iPhone's island or notch, kept clear on both
    /// sides so the game stays centred. The foldable has only a small camera hole (the game
    /// may run under it, as on any punch-hole phone) and a status bar strip that games hide,
    /// and the home indicator floats over the game anywhere.
    static func gameRoom(size: CGSize, insets: UIEdgeInsets) -> CGRect {
        let full = CGRect(origin: .zero, size: size)
        let short = min(size.width, size.height), long = max(size.width, size.height)
        if short >= 440 && long > 0 && short / long > 0.6 { return full }
        return size.width > size.height
            ? full.insetBy(dx: max(insets.left, insets.right), dy: 0)
            : full.insetBy(dx: 0, dy: insets.top)
    }

    /// The gap between the DS and 3DS screens when they fill the display.
    static let controllerOnlyScreenGap: CGFloat = 6
    /// The small see-through Menu key in the corner.
    static let controllerOnlyMenuSide: CGFloat = 36

    /// A game controller is connected: no skin, the game as large as fits in the safe area at
    /// its own shape (the DS and 3DS screens stacked upright, side by side on its side, the
    /// touch screen still taking touches), and small Menu and Home keys in a corner.
    static func controllerOnly(size: CGSize, insets: UIEdgeInsets, platform: GamePlatform, stretch: Bool = false) -> SkinLayout {
        var layout = SkinLayout()
        layout.size = size
        layout.controllerOnly = true
        layout.mode = size.width > size.height ? .landscape : .portrait
        layout.hasTouchScreen = platform.hasTouchScreen
        layout.touchArea = platform.touchScreenArea
        layout.touchPixels = platform.touchScreenSize
        layout.hasShoulders = platform.hasShoulders
        layout.hasFaceDiamond = platform.hasFourFaceButtons
        let safe = gameRoom(size: size, insets: insets)
        func centre(_ rect: CGRect) -> CGRect {
            CGRect(x: size.width / 2 - rect.width / 2, y: size.height / 2 - rect.height / 2, width: rect.width, height: rect.height)
        }
        if platform.hasTouchScreen {
            let topAspect = topScreenAspect(threeDS: platform == .n3ds), lowerAspect: CGFloat = 4.0 / 3.0
            let gap = controllerOnlyScreenGap
            if layout.mode == .landscape {
                let s = min(safe.height, (safe.width - gap) / (topAspect + lowerAspect))
                let block = centre(CGRect(x: 0, y: 0, width: s * (topAspect + lowerAspect) + gap, height: s))
                let x0 = block.minX, y0 = block.minY
                layout.upperScreen = CGRect(x: x0, y: y0, width: s * topAspect, height: s)
                layout.lowerScreen = CGRect(x: layout.upperScreen.maxX + gap, y: y0, width: s * lowerAspect, height: s)
            } else {
                let s = min((safe.height - gap) / 2, safe.width / topAspect)
                let block = centre(CGRect(x: 0, y: 0, width: s * topAspect, height: 2 * s + gap))
                let y0 = block.minY, midX = block.midX
                layout.upperScreen = CGRect(x: midX - s * topAspect / 2, y: y0, width: s * topAspect, height: s)
                layout.lowerScreen = CGRect(x: midX - s * lowerAspect / 2, y: layout.upperScreen.maxY + gap,
                                            width: s * lowerAspect, height: s)
            }
            layout.upperBezel = layout.upperScreen
            layout.lowerBezel = layout.lowerScreen
            layout.screen = layout.upperScreen.union(layout.lowerScreen)
        } else if stretch {
            layout.screen = safe
            layout.stretched = true
        } else {
            layout.screen = centre(fit(DisplaySettings.aspect(for: platform), in: safe))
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
        // Home beside it, towards the middle of the display, where there's room off the game.
        let towardsMiddle: CGFloat = layout.menu.midX < size.width / 2 ? 1 : -1
        let besideAcross = layout.menu.offsetBy(dx: towardsMiddle * (side + 10), dy: 0)
        let besideDown = layout.menu.offsetBy(dx: 0, dy: (layout.menu.midY < size.height / 2 ? 1 : -1) * (side + 10))
        let clear = { (c: CGRect) in !game.contains { $0.insetBy(dx: -4, dy: -4).intersects(c) } }
        layout.home = [besideAcross, besideDown].first(where: clear)
            ?? (layout.lowerScreen.intersects(besideAcross) ? besideDown : besideAcross)
        return layout
    }
}
