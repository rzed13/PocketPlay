// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

// The on-screen handheld. There are original PocketPlay skins for each kind
// of game, picked from the game file itself:
//   classic: grey body, maroon A/B, slanted Start/Select (Game Boy games)
//   color:   grape-purple body, dark keys (Game Boy Color games)
//   advance: indigo body, L/R shoulders, lavender A/B (Game Boy Advance games)
//   pad:     a two-handled home-console pad in pale grey, the d-pad and a
//            diamond of four coloured keys in round lobes (SNES games)
//   clamshell: a graphite folding handheld with two stacked screens, the
//            lower one touch-sensitive, a diamond of four keys and L/R (DS games);
//            in deep blue with a wide top screen and a circle pad above the
//            d-pad for 3DS games
// They echo the shapes and colours of the era's handhelds but use our own
// name and no console maker's logos or wording.
//
// The skin sits on top of the game screen: the body is drawn with a hole
// where the screen is, so controls can overlap the picture (half see-through)
// when there isn't room beside it.
// Touches are tracked in UIKit so several fingers work at once and a thumb
// can slide between buttons, the way it does on real hardware.

// MARK: - Style

struct SkinStyle {
    enum Kind { case classic, color, advance, pad, clamshell }

    var kind: Kind
    var bodyTop: UIColor
    var bodyBottom: UIColor
    var bezel: UIColor
    var dpad: UIColor
    var key: UIColor          // A and B
    var keyText: UIColor
    var pill: UIColor         // Start and Select
    var shoulder: UIColor     // L and R
    var label: UIColor        // printing on the body
    var led: UIColor
    var speaker: UIColor
    /// The pad's four face keys, each its own colour (A, B, X, Y); nil uses `key`.
    var faceKeys: [GameButton: UIColor]?

    var stripeTop = UIColor(red: 0.55, green: 0.14, blue: 0.32, alpha: 1)
    var stripeBottom = UIColor(red: 0.17, green: 0.21, blue: 0.46, alpha: 1)
    /// Set for colour options, so menus pick up the body colour.
    var accentOverride: UIColor?

    /// Highlight colour for menus that go with this skin.
    var accent: UIColor {
        if let accentOverride { return accentOverride }
        switch kind {
        case .classic: return key
        case .color: return UIColor(red: 0.58, green: 0.40, blue: 0.86, alpha: 1)
        case .advance: return UIColor(red: 0.45, green: 0.42, blue: 0.88, alpha: 1)
        case .pad: return UIColor(red: 0.40, green: 0.36, blue: 0.70, alpha: 1)
        case .clamshell: return UIColor(red: 0.36, green: 0.52, blue: 0.80, alpha: 1)
        }
    }

    /// The colour of one face key.
    func keyColor(_ button: GameButton) -> UIColor { faceKeys?[button] ?? key }

    init(platform: GamePlatform) {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat, _ a: CGFloat = 1) -> UIColor {
            UIColor(red: r, green: g, blue: b, alpha: a)
        }
        switch platform {
        case .gb:
            kind = .classic
            bodyTop = rgb(0.82, 0.81, 0.78); bodyBottom = rgb(0.73, 0.72, 0.69)
            bezel = rgb(0.34, 0.35, 0.42)
            dpad = rgb(0.17, 0.17, 0.19)
            key = rgb(0.64, 0.15, 0.37); keyText = rgb(1, 0.92, 0.96, 0.9)
            pill = rgb(0.55, 0.55, 0.59); shoulder = pill
            label = rgb(0.17, 0.21, 0.46)
            led = rgb(0.92, 0.16, 0.16)
            speaker = rgb(0.45, 0.44, 0.42)
        case .gbc:
            kind = .color
            bodyTop = rgb(0.45, 0.29, 0.66); bodyBottom = rgb(0.31, 0.18, 0.49)
            bezel = rgb(0.10, 0.10, 0.12)
            dpad = rgb(0.18, 0.18, 0.21)
            key = rgb(0.22, 0.22, 0.25); keyText = rgb(0.92, 0.90, 0.96, 0.85)
            pill = rgb(0.20, 0.20, 0.23); shoulder = pill
            label = rgb(1, 1, 1, 0.78)
            led = rgb(0.95, 0.20, 0.20)
            speaker = rgb(0.16, 0.09, 0.26)
        case .gba:
            kind = .advance
            bodyTop = rgb(0.34, 0.30, 0.66); bodyBottom = rgb(0.24, 0.20, 0.51)
            bezel = rgb(0.08, 0.08, 0.10)
            dpad = rgb(0.20, 0.20, 0.25)
            key = rgb(0.82, 0.80, 0.90); keyText = rgb(0.30, 0.27, 0.52, 0.95)
            pill = rgb(0.20, 0.20, 0.25); shoulder = rgb(0.74, 0.74, 0.80)
            label = rgb(1, 1, 1, 0.72)
            led = rgb(0.30, 0.90, 0.45)
            speaker = rgb(0.15, 0.12, 0.33)
        case .snes:
            kind = .pad
            bodyTop = rgb(0.84, 0.84, 0.86); bodyBottom = rgb(0.74, 0.74, 0.77)
            bezel = rgb(0.10, 0.10, 0.12)
            dpad = rgb(0.20, 0.20, 0.22)
            key = rgb(0.45, 0.40, 0.70); keyText = rgb(1, 1, 1, 0.85)
            pill = rgb(0.42, 0.42, 0.46); shoulder = rgb(0.66, 0.66, 0.70)
            label = rgb(0.30, 0.30, 0.36)
            led = rgb(0.92, 0.16, 0.16)
            speaker = rgb(0.45, 0.45, 0.48)
            // The four keys in the colours of that era's pads: warm on the right and
            // bottom, cool on the top and left.
            faceKeys = [.a: rgb(0.82, 0.16, 0.20), .b: rgb(0.95, 0.75, 0.10),
                        .x: rgb(0.16, 0.36, 0.80), .y: rgb(0.10, 0.58, 0.30)]
        case .nds:
            // Matte graphite shell, pale grey keys with dark lettering, like the
            // folding handhelds of that time.
            kind = .clamshell
            bodyTop = rgb(0.33, 0.34, 0.37); bodyBottom = rgb(0.24, 0.25, 0.28)
            bezel = rgb(0.08, 0.08, 0.10)
            dpad = rgb(0.16, 0.16, 0.18)
            key = rgb(0.80, 0.81, 0.83); keyText = rgb(0.20, 0.20, 0.24, 0.9)
            pill = rgb(0.16, 0.16, 0.18); shoulder = rgb(0.56, 0.57, 0.60)
            label = rgb(1, 1, 1, 0.7)
            led = rgb(0.30, 0.85, 0.40)
            speaker = rgb(0.12, 0.12, 0.14)
        case .n3ds:
            // The same folding shape in a deep metallic blue, with silver keys.
            kind = .clamshell
            bodyTop = rgb(0.16, 0.22, 0.38); bodyBottom = rgb(0.10, 0.14, 0.26)
            bezel = rgb(0.06, 0.06, 0.08)
            dpad = rgb(0.12, 0.13, 0.16)
            key = rgb(0.84, 0.86, 0.90); keyText = rgb(0.16, 0.20, 0.32, 0.9)
            pill = rgb(0.12, 0.13, 0.16); shoulder = rgb(0.58, 0.62, 0.70)
            label = rgb(1, 1, 1, 0.7)
            led = rgb(0.30, 0.65, 0.95)
            speaker = rgb(0.07, 0.09, 0.15)
            accentOverride = rgb(0.38, 0.58, 0.92)
        }
    }
}

// MARK: - Layout

struct SkinLayout {
    /// Shapes the layout handles, worked out from the size alone.
    enum Mode {
        case portrait       // phone-sized portrait (e.g. a foldable when closed)
        case widePortrait   // tablet-like portrait (e.g. a foldable when open)
        case landscape
    }

    var mode: Mode = .portrait
    /// The area laid out: the whole display.
    var size: CGSize = .zero
    /// How solid the controls are drawn (Edit Layout's opacity), 0.2–1.
    var controlOpacity: Double = 1
    var screen: CGRect = .zero
    var bezel: CGRect = .zero
    var wordmark: CGRect = .zero
    var dpad: CGRect = .zero
    var a: CGRect = .zero
    var b: CGRect = .zero
    /// The pad's other two face keys (SNES): X above A and B, Y to their left.
    var x: CGRect = .zero
    var y: CGRect = .zero
    /// A, B, X and Y in a diamond, mirroring the d-pad across the display.
    var hasFaceDiamond = false
    var start: CGRect = .zero
    var select: CGRect = .zero
    var l: CGRect = .zero
    var r: CGRect = .zero
    var menu: CGRect = .zero
    /// Where "MENU" is printed under the menu key (landscape only).
    var menuLabel: CGRect = .zero
    /// Back to the library (like the pause menu's Home), and its label in landscape.
    var home: CGRect = .zero
    var homeLabel: CGRect = .zero
    var speaker: CGRect = .zero
    /// Power light and (original model) accent stripes, drawn on the body in landscape.
    var led: CGRect = .zero
    var stripes: CGRect = .zero
    var hasShoulders = false
    /// Two stacked screens (DS, 3DS), the lower one taking touches.
    var hasTouchScreen = false
    /// The touch screen within the picture (fractions of its size), and its pixels.
    var touchArea = CGRect(x: 0, y: 0.5, width: 1, height: 0.5)
    var touchPixels = CGSize(width: 256, height: 192)
    /// The 3DS's analog circle pad, above the d-pad; empty otherwise.
    var circlePad: CGRect = .zero
    /// Full-screen landscape: the game fills the display and see-through controls float over it.
    var overlay = false
    /// Stretch to Fill: the picture fills `screen` whatever its shape.
    var stretched = false
    /// Presses A and B together (full-screen landscape).
    var ab: CGRect = .zero
    var roundStartSelect = false
    /// A plain black frame around the screen (open foldable, wide portrait, landscape).
    var blackBezel = false
    /// Rounds the screen's top corners to follow a curved display edge.
    var screenTopCornerRadius: CGFloat = 0
    /// The display's size and corner rounding (landscape), so the shoulders can follow the curve.
    var displaySize: CGSize = .zero
    var displayCorner: CGFloat = 0
    /// The screen and its frame follow the display's rounded top-right corner
    /// (the folded foldable's outer edge, where the corner is big).
    var followsTopRightCorner = false
    /// A phone held upright, single screen: the game edge to edge on black at the top and
    /// a controller panel across the bottom, its top edge cut by a notch holding the
    /// wordmark, with L and R (if any) as tabs either side of it.
    var phonePortrait = false
    /// A game controller is in use: no skin, just the game and a small Menu key
    /// (`controlOpacity` fades it out and back).
    var controllerOnly = false
    /// Phone portrait: where the panel's edge runs beside the notch, and the notch itself
    /// (its floor is the panel's top between the tabs).
    var panelTop: CGFloat = 0
    var notch: CGRect = .zero

    /// Corner radius of the foldable's inner display, measured in its simulator
    /// (59 pt). A fixed value, so the app doesn't rely on private screen APIs.
    static let foldableDisplayCornerRadius: CGFloat = 59

    // The DS skins (DSSkin.swift): a full clamshell where there's room, a compact
    // pad on phones. The two screens sit apart, each in its own dark frame.
    enum DSLook { case none, clamshell, compact }
    var dsLook: DSLook = .none
    /// The top and touch screens when drawn apart; `screen` is then the area round both.
    var upperScreen: CGRect = .zero
    var lowerScreen: CGRect = .zero
    var upperBezel: CGRect = .zero
    var lowerBezel: CGRect = .zero
    /// Compact: the inset panel holding both screens. Clamshell on its side: the glass round both.
    var panel: CGRect = .zero
    /// Clamshell upright: the lid, the hinge across the middle and the lower half.
    var lid: CGRect = .zero
    var hinge: CGRect = .zero
    var base: CGRect = .zero
    /// Clamshell: speaker grilles beside the top screen, a small mark under each.
    var speakers: [CGRect] = []
    var speakerMarks: [CGRect] = []
    /// Clamshell upright: where the hinge's seams cross it.
    var hingeSeams: [CGFloat] = []
    /// Clamshell: the power and charge lights, with their labels.
    var ledRow: CGRect = .zero
    /// Compact: the names of Menu, Start and Select, printed beside their keys.
    struct KeyLabel { var text: String; var frame: CGRect; var size: CGFloat = 12 }
    var keyLabels: [KeyLabel] = []
    /// The DS and 3DS power and charge lights (the dots) and their printed names.
    var powerLight: CGRect = .zero
    var chargeLight: CGRect = .zero
    var lightLabels: [KeyLabel] = []

    var landscape: Bool { mode == .landscape }

    /// The lower of the two stacked screens (DS, 3DS), which takes touches; empty otherwise.
    var touchScreen: CGRect {
        guard hasTouchScreen, !screen.isEmpty else { return .zero }
        // The screens drawn apart: the lower one shows just the touch screen.
        if !lowerScreen.isEmpty { return lowerScreen }
        return CGRect(x: screen.minX + touchArea.minX * screen.width, y: screen.minY + touchArea.minY * screen.height,
                      width: touchArea.width * screen.width, height: touchArea.height * screen.height)
    }

    /// Where a point on the touch screen lands in its pixels (256 x 192 on DS,
    /// 320 x 240 on 3DS), or nil off it.
    func touchScreenPixel(at point: CGPoint) -> (x: Int, y: Int)? {
        let rect = touchScreen
        guard !rect.isEmpty, rect.contains(point) else { return nil }
        let w = Int(touchPixels.width), h = Int(touchPixels.height)
        let x = Int((point.x - rect.minX) / rect.width * touchPixels.width)
        let y = Int((point.y - rect.minY) / rect.height * touchPixels.height)
        return (min(max(x, 0), w - 1), min(max(y, 0), h - 1))
    }

    /// Where the circle pad is pushed: -1...1 on each axis, up positive.
    func circlePadValue(at point: CGPoint) -> SIMD2<Float> {
        guard !circlePad.isEmpty else { return .zero }
        let radius = circlePad.width * 0.42
        var dx = (point.x - circlePad.midX) / radius, dy = (circlePad.midY - point.y) / radius
        let length = hypot(dx, dy)
        if length < 0.12 { return .zero }   // a small dead zone at rest
        if length > 1 { dx /= length; dy /= length }
        return SIMD2(Float(dx), Float(dy))
    }

    /// The 3DS's left side, in the d-pad's square: the circle pad in its top-left
    /// quarter and a d-pad in the bottom-right, as on the hardware. Together they
    /// fill the same square, so they line up with the buttons like a lone d-pad.
    private mutating func placeCirclePad() {
        guard !dpad.isEmpty else { return }
        let area = dpad, gap = area.width * 0.04
        circlePad = CGRect(x: area.minX, y: area.minY, width: area.width / 2, height: area.height / 2)
        dpad = CGRect(x: area.midX + gap, y: area.midY + gap, width: area.width / 2 - gap, height: area.height / 2 - gap)
    }

    init() {}

    init(size: CGSize, insets: UIEdgeInsets, platform: GamePlatform, fullScreen: Bool = false,
         stretch: Bool = false, dsScreens: DSScreensSetting = .stacked) {
        let aspect = DisplaySettings.aspect(for: platform)
        self.size = size
        hasShoulders = platform.hasShoulders
        hasTouchScreen = platform.hasTouchScreen
        touchArea = platform.touchScreenArea
        touchPixels = platform.touchScreenSize
        hasFaceDiamond = platform.hasFourFaceButtons
        roundStartSelect = platform == .gba
        // Full screen is for landscape only: upright, the DS and 3DS keep their skins.
        if (platform == .nds || platform == .n3ds) && !(fullScreen && size.width > size.height) {
            layoutDS(size: size, insets: insets, platform: platform)
            return
        }
        if size.width > size.height {
            mode = .landscape
            let short = size.height, long = size.width
            if fullScreen {
                layoutOverlay(size: size, insets: insets, aspect: aspect)
                if hasTouchScreen && dsScreens == .sideBySide {
                    placeScreensSideBySide(size: size, insets: insets, threeDS: platform == .n3ds)
                } else if stretch && !hasTouchScreen {
                    stretchToRoom(size: size, insets: insets)
                }
            } else if short >= 440 && short < 560 && short / long > 0.6 {
                // The folded foldable on its side: nearly square, so the screen
                // goes on top and every control along the bottom.
                layoutCompactLandscape(size: size, insets: insets, aspect: aspect)
            } else {
                layoutLandscape(size: size, insets: insets, aspect: aspect)
            }
        } else {
            // Wider than any phone held upright: an unfolded foldable or a tablet.
            mode = size.width >= 560 ? .widePortrait : .portrait
            if Self.isRegularPhone(size: size) && !hasTouchScreen {
                layoutPhonePortrait(size: size, insets: insets, aspect: aspect, platform: platform)
            } else {
                layoutPortrait(size: size, insets: insets, aspect: aspect, platform: platform)
            }
        }
        if platform.hasCirclePad { placeCirclePad() }
        if hasFaceDiamond && !fullScreen && !phonePortrait {
            centreShouldersOverLobes()
            sizePadLobes()
        }
    }

    /// The pad's moulded lobes, one round the d-pad and one round the keys, both the same
    /// size: as big as on the pad, but kept on the display and clear of everything else.
    var padLobeRadius: CGFloat = 0
    var padLobeCentres: (left: CGPoint, right: CGPoint) {
        let keys = [a, b, x, y].reduce(CGRect.null) { $0.union($1) }
        return (CGPoint(x: dpad.midX, y: dpad.midY), CGPoint(x: keys.midX, y: keys.midY))
    }

    /// How far a point is from a rectangle (0 inside it).
    static func distance(from point: CGPoint, to rect: CGRect) -> CGFloat {
        let dx = max(rect.minX - point.x, 0, point.x - rect.maxX), dy = max(rect.minY - point.y, 0, point.y - rect.maxY)
        return hypot(dx, dy)
    }

    /// What the lobes keep clear of: the shoulders, Menu and Home with their names, the
    /// screen's frame and the wordmark.
    var padLobeObstacles: [CGRect] {
        [l, r, menu, menuLabel, home, homeLabel, bezel.isEmpty ? screen : bezel, wordmark].filter { !$0.isEmpty }
    }

    /// The rim left round the d-pad and keys inside their lobes, as a share of the lobe's diameter.
    static let padLobeMargin: CGFloat = 0.09
    /// How far the cross reaches from its centre (its arms' outer corners), per unit of its side.
    static let crossReach: CGFloat = (0.25 + 1.0 / 36).squareRoot()

    private mutating func sizePadLobes() {
        guard !dpad.isEmpty else { return }
        var keys = [a, b, x, y].reduce(CGRect.null) { $0.union($1) }
        let (left, right) = padLobeCentres
        let side = max(dpad.width, keys.width)
        var radius = min(side * 0.72, left.x - 4, size.width - right.x - 4, size.height - max(left.y, right.y) - 4)
        for obstacle in padLobeObstacles {
            radius = min(radius, Self.distance(from: left, to: obstacle) - 4, Self.distance(from: right, to: obstacle) - 4)
        }
        radius = max(radius, side * 0.45)
        // The cross and the keys sit wholly inside, an even rim round them: where the lobe
        // can't grow, they get a little smaller, each about its own centre.
        let inner = radius * (1 - 2 * Self.padLobeMargin)
        let dpadReach = dpad.width * Self.crossReach, keysReach = keys.width / 2
        let scale = min(1, inner / max(dpadReach, keysReach))
        if scale < 1 {
            dpad = Self.square(center: left, side: (dpad.width * scale).rounded(.down))
            for key in [\SkinLayout.a, \.b, \.x, \.y] {
                let k = self[keyPath: key]
                let c = CGPoint(x: right.x + (k.midX - right.x) * scale, y: right.y + (k.midY - right.y) * scale)
                self[keyPath: key] = Self.square(center: c, side: (k.width * scale).rounded(.down))
            }
            keys = [a, b, x, y].reduce(CGRect.null) { $0.union($1) }
        }
        padLobeRadius = radius
    }

    /// The pad: L centred over the d-pad and R over the keys (where their lobes go), the same
    /// size and height, mirrored about the middle. They narrow if they must, to stay on the
    /// display and clear of everything else; Menu and Home follow R where they sat under it.
    private mutating func centreShouldersOverLobes() {
        guard hasShoulders, !l.isEmpty, !r.isEmpty, !dpad.isEmpty else { return }
        let keys = [a, b, x, y].reduce(CGRect.null) { $0.union($1) }
        let leftX = dpad.midX, rightX = keys.midX
        let oldR = r
        let top = min(l.minY, r.minY), height = min(l.height, r.height)
        var width = max(l.width, r.width)
        let corner = displayCorner
        let others = ([dpad, a, b, x, y, select, start, wordmark, bezel.isEmpty ? screen : bezel, circlePad]
                      + (abs(menu.midX - oldR.midX) < 1 ? [] : [menu, menuLabel, home, homeLabel]))
            .filter { !$0.isEmpty }.map { $0.insetBy(dx: -4, dy: -4) }
        func place(_ w: CGFloat) -> (CGRect, CGRect) {
            (CGRect(x: leftX - w / 2, y: top, width: w, height: height), CGRect(x: rightX - w / 2, y: top, width: w, height: height))
        }
        func fits(_ pair: (CGRect, CGRect)) -> Bool {
            [pair.0, pair.1].allSatisfy { rect in
                rect.minX >= 2 && rect.maxX <= size.width - 2
                    && (corner == 0 || Self.insideCorners(rect, size: size, radius: corner, margin: 2) == rect)
                    && !others.contains { $0.intersects(rect) }
            }
        }
        while !fits(place(width)), width > 56 { width -= 1 }
        guard fits(place(width)) else { return }
        (l, r) = place(width)
        // Menu and Home sat under R: they move with it.
        if abs(menu.midX - oldR.midX) < 1 {
            let dx = r.midX - oldR.midX
            menu = menu.offsetBy(dx: dx, dy: 0)
            menuLabel = menuLabel.isEmpty ? menuLabel : menuLabel.offsetBy(dx: dx, dy: 0)
            home = home.isEmpty ? home : home.offsetBy(dx: dx, dy: 0)
            homeLabel = homeLabel.isEmpty ? homeLabel : homeLabel.offsetBy(dx: dx, dy: 0)
        }
    }

    /// How much smaller the controls are on the open foldable on its side.
    static let openLandscapeTrim: CGFloat = 0.87

    static func square(center: CGPoint, side: CGFloat) -> CGRect {
        CGRect(x: center.x - side / 2, y: center.y - side / 2, width: side, height: side)
    }

    static func pill(center: CGPoint, width: CGFloat, height: CGFloat) -> CGRect {
        CGRect(x: center.x - width / 2, y: center.y - height / 2, width: width, height: height)
    }

    // MARK: Phone portrait

    /// Where things sit on a phone held upright, as fractions of its width (W) and height (H).
    enum PhonePortrait {
        static let screenTop: CGFloat = 0.149        // H
        static let screenBottom: CGFloat = 0.456     // H (the 3:2 picture at full width)
        static let tabTop: CGFloat = 0.6075          // H: the panel's edge beside the notch, and L/R's top
        static let tabBottom: CGFloat = 0.6525       // H
        static let panelTop: CGFloat = 0.625         // H: the notch's floor
        static let tabWidth: CGFloat = 0.336         // W: each tab, and so the notch spans 0.336–0.664
        static let wordmarkY: CGFloat = 0.611        // H, centre
        static let dpadCentre = CGPoint(x: 0.246, y: 0.7835)
        static let dpadSide: CGFloat = 0.406         // W
        static let bCentre = CGPoint(x: 0.650, y: 0.8175)
        static let aCentre = CGPoint(x: 0.867, y: 0.7515)
        static let key: CGFloat = 0.18               // W
        static let diamondBox = CGRect(x: 0.55, y: 0.70, width: 0.41, height: 0.17)
        static let diamondKey: CGFloat = 0.15        // W
        static let smallKey: CGFloat = 0.06          // W
        static let rowY: CGFloat = 0.9275            // H, key centres
        static let labelY: CGFloat = 0.956           // H, label centres
        // Menu · Home · Select · Start, evenly apart (Menu and Start where the reference has them).
        static let menuX: CGFloat = 0.078, startX: CGFloat = 0.590   // W
        static let homeX: CGFloat = menuX + (startX - menuX) / 3, selectX: CGFloat = menuX + 2 * (startX - menuX) / 3
    }

    private mutating func layoutPhonePortrait(size: CGSize, insets: UIEdgeInsets, aspect: CGFloat, platform: GamePlatform) {
        typealias P = PhonePortrait
        let w = size.width, h = size.height
        phonePortrait = true
        blackBezel = true
        roundStartSelect = true
        func at(_ fx: CGFloat, _ fy: CGFloat) -> CGPoint { CGPoint(x: fx * w, y: fy * h) }

        // The panel, its notch and the tabs.
        panelTop = (P.tabTop * h).rounded()
        let notchFloor = (P.panelTop * h).rounded()
        let tab = (P.tabWidth * w).rounded()
        notch = CGRect(x: tab, y: panelTop, width: w - 2 * tab, height: notchFloor - panelTop)
        if hasShoulders {
            let tabHeight = ((P.tabBottom - P.tabTop) * h).rounded()
            l = CGRect(x: 0, y: panelTop, width: tab, height: tabHeight)
            r = CGRect(x: w - tab, y: panelTop, width: tab, height: tabHeight)
        }
        wordmark = CGRect(x: notch.minX, y: P.wordmarkY * h - 9, width: notch.width, height: 18)

        // The game: full width, its top at 0.149 H; a tall picture moves up (not into the
        // Dynamic Island or notch) and then narrows to stay clear of the panel.
        let safeTop = insets.top + 4
        let screenBottomLimit = min(panelTop, wordmark.minY) - 8
        var screenWidth = w, screenHeight = w / aspect
        var top = P.screenTop * h
        if top + screenHeight > screenBottomLimit { top = max(safeTop, screenBottomLimit - screenHeight) }
        if top + screenHeight > screenBottomLimit {
            screenHeight = screenBottomLimit - top
            screenWidth = screenHeight * aspect
        }
        // A shorter picture is centred in the 3:2 picture's band.
        let band = (P.screenTop * h)...(P.screenBottom * h)
        if top == band.lowerBound && top + screenHeight < band.upperBound {
            top += ((band.upperBound - band.lowerBound) - screenHeight) / 2
        }
        screen = CGRect(x: (w - screenWidth) / 2, y: top, width: screenWidth, height: screenHeight).integral
        bezel = screen

        // The d-pad, and A and B (or the four keys of the pad in a diamond).
        let dpadSide = (P.dpadSide * w).rounded()
        dpad = Self.square(center: at(P.dpadCentre.x, P.dpadCentre.y), side: dpadSide)
        if hasFaceDiamond {
            let box = CGRect(x: P.diamondBox.minX * w, y: P.diamondBox.minY * h,
                             width: P.diamondBox.width * w, height: P.diamondBox.height * h)
            let key = (P.diamondKey * w).rounded()
            let dx = (box.width - key) / 2
            // Apart enough that no two keys touch, even on a short phone.
            let dy = max((box.height - key) / 2, ((key + 6) * (key + 6) - dx * dx).squareRoot())
            let c = CGPoint(x: box.midX, y: dpad.midY)
            a = Self.square(center: CGPoint(x: c.x + dx, y: c.y), side: key)
            y = Self.square(center: CGPoint(x: c.x - dx, y: c.y), side: key)
            x = Self.square(center: CGPoint(x: c.x, y: c.y - dy), side: key)
            b = Self.square(center: CGPoint(x: c.x, y: c.y + dy), side: key)
        } else {
            let key = (P.key * w).rounded()
            a = Self.square(center: at(P.aCentre.x, P.aCentre.y), side: key)
            b = Self.square(center: at(P.bCentre.x, P.bCentre.y), side: key)
        }

        // Menu, Home, Select and Start: small round keys along the bottom, named underneath,
        // above the home indicator.
        let small = max((P.smallKey * w).rounded(), 22)
        let labelHeight: CGFloat = 14
        var rowY = P.rowY * h
        var labelY = P.labelY * h
        let floor = h - max(insets.bottom - 6, 2)
        if labelY + labelHeight / 2 > floor { let lift = labelY + labelHeight / 2 - floor; rowY -= lift; labelY -= lift }
        menu = Self.square(center: CGPoint(x: P.menuX * w, y: rowY), side: small)
        select = Self.square(center: CGPoint(x: P.selectX * w, y: rowY), side: small)
        start = Self.square(center: CGPoint(x: P.startX * w, y: rowY), side: small)
        menuLabel = CGRect(x: menu.midX - 30, y: labelY - labelHeight / 2, width: 60, height: labelHeight)
        home = Self.square(center: CGPoint(x: P.homeX * w, y: rowY), side: small)
        homeLabel = CGRect(x: home.midX - 30, y: labelY - labelHeight / 2, width: 60, height: labelHeight)
        speaker = .zero
        led = .zero
    }

    /// Phone portrait: Select and Start's names, centred at the same height as Menu's.
    var phonePortraitLabelY: CGFloat { menuLabel.minY }

    // MARK: Portrait

    private mutating func layoutPortrait(size: CGSize, insets: UIEdgeInsets, aspect: CGFloat, platform: GamePlatform) {
        let w = size.width, h = size.height
        let top = insets.top + 6

        if mode == .widePortrait {
            // Screen edge to edge across the top, so the display's own frame is its
            // bezel; a thin black edge below it separates it from the controls.
            let edge: CGFloat = 4
            var screenWidth = w
            var screenHeight = screenWidth / aspect
            let maxHeight = h * (hasTouchScreen ? 0.72 : 0.64)
            if screenHeight > maxHeight {
                screenHeight = maxHeight
                screenWidth = screenHeight * aspect
            }
            screen = CGRect(x: (w - screenWidth) / 2, y: 0, width: screenWidth, height: screenHeight)
            bezel = CGRect(x: 0, y: 0, width: w, height: screen.maxY + edge)
            blackBezel = true
            // The picture's top corners follow the display's curve.
            if screen.minX < 1 {
                screenTopCornerRadius = Self.foldableDisplayCornerRadius
            }
            wordmark = CGRect(x: 0, y: bezel.maxY + 6, width: w, height: 22)
        } else {
            // Screen and its bezel take about half the display.
            let margin: CGFloat = 8, side: CGFloat = 10, bottomStrip: CGFloat = 10
            let topStrip: CGFloat = 18
            // The Game Boy and Game Boy Color on the folded foldable: their near-square
            // picture gets more of the display, the controls below still fit.
            let gbOnCover = !hasShoulders && !hasFaceDiamond && !hasTouchScreen
                && SkinLayout.coverCamera(size: size, insets: insets) != nil
            let blockMax = h * (hasTouchScreen ? 0.6 : gbOnCover ? 0.57 : 0.5) - top
            var screenWidth = w - 2 * margin - 2 * side
            var screenHeight = screenWidth / aspect
            if screenHeight + topStrip + bottomStrip > blockMax {
                screenHeight = blockMax - topStrip - bottomStrip
                screenWidth = screenHeight * aspect
            }
            // The folded foldable's camera, in a top corner: if narrowing the picture a
            // little clears it, do that. Otherwise (the wide GBA picture) the whole bezel
            // moves down below the camera, keeping its size and its even frame, with plain
            // skin above it; the controls move down with it.
            var blockTop = top
            if let camera = Self.coverCamera(size: size, insets: insets) {
                let picture = CGRect(x: (w - screenWidth) / 2, y: top + topStrip, width: screenWidth, height: screenHeight)
                let narrow = 2 * (camera.midX > w / 2 ? camera.minX - w / 2 : w / 2 - camera.maxX)
                if picture.intersects(camera) {
                    if narrow >= screenWidth * 0.95 {
                        screenWidth = narrow
                        screenHeight = screenWidth / aspect
                    } else {
                        blockTop = camera.maxY
                    }
                }
            }
            let bezelWidth = screenWidth + 2 * side
            bezel = CGRect(x: (w - bezelWidth) / 2, y: blockTop,
                           width: bezelWidth, height: screenHeight + topStrip + bottomStrip)
            screen = CGRect(x: (w - screenWidth) / 2, y: bezel.minY + topStrip,
                            width: screenWidth, height: screenHeight)
            wordmark = CGRect(x: bezel.minX, y: bezel.maxY + 4, width: bezel.width, height: 22)
            let corner = Self.displayCornerRadius(size: size, insets: insets)
            // The frame follows the display's rounded corner only while it reaches it.
            if platform == .gba && corner >= Self.foldableDisplayCornerRadius && bezel.minY < corner {
                displaySize = size
                displayCorner = corner
                followsTopRightCorner = true
            }
        }

        let area = CGRect(x: 0, y: wordmark.maxY + 4, width: w,
                          height: h - max(insets.bottom, 10) - (wordmark.maxY + 4))
        layoutPortraitControls(in: area, platform: platform)
    }

    /// Menu, Home, Select and Start upright on the foldable: a size bigger than before (52×26).
    static let portraitKey = CGSize(width: 62, height: 30)

    /// A phone's display (not a foldable, folded or open): its short side is under 450 pt.
    static func isRegularPhone(size: CGSize) -> Bool { min(size.width, size.height) < 450 }

    /// The gap between the GBA's L and R and the controls under them on a phone.
    static let shoulderGap: CGFloat = 10

    /// GBA on a phone: L sits just above the d-pad and R just above A and B, each the
    /// same small gap from what's under it, so they group with the controls they're used with.
    private mutating func dropShouldersToControls(top: CGFloat) {
        guard hasShoulders, roundStartSelect else { return }
        let gap = Self.shoulderGap
        // Down to just above the higher of the d-pad and A/B, level with each other, the
        // same size and mirror images across the display.
        let y = max(top, min(dpad.minY - gap - l.height, min(a.minY, b.minY) - gap - r.height))
        l.origin.y = y
        r = CGRect(x: bounds.width - l.maxX, y: y, width: l.width, height: l.height)
    }

    private mutating func layoutPortraitControls(in area: CGRect, platform: GamePlatform) {
        let w = area.width, margin: CGFloat = 12
        let shoulderHeight: CGFloat = hasShoulders ? 40 : 0
        if hasShoulders {
            let shoulderWidth = min(w * 0.28, 170)
            l = CGRect(x: margin, y: area.minY, width: shoulderWidth, height: shoulderHeight)
            r = CGRect(x: w - margin - shoulderWidth, y: area.minY, width: shoulderWidth, height: shoulderHeight)
        }
        // Menu and Home side by side between the shoulders, Select and Start under them at the
        // bottom: all four one size, the two pairs mirrored about the middle.
        let key = Self.portraitKey, offset = key.width / 2 + 7
        menu = Self.pill(center: CGPoint(x: w / 2 - offset, y: area.minY + key.height / 2 + 3), width: key.width, height: key.height)
        home = Self.pill(center: CGPoint(x: w / 2 + offset, y: menu.midY), width: key.width, height: key.height)
        roundStartSelect = false

        let startSelectY = area.maxY - 30
        let bandTop = area.minY + max(shoulderHeight + 10, 34)
        let bandBottom = startSelectY - 24
        let band = max(bandBottom - bandTop, 60)
        let midY = bandTop + band / 2

        let dpadSide = min(w * 0.40, 190, band * 0.95)
        dpad = Self.square(center: CGPoint(x: margin + 10 + dpadSide / 2, y: midY), side: dpadSide)

        let button = min(w * 0.18, 86, band * 0.46)
        let tilt: CGFloat = platform == .gb ? 0.45 : (platform == .gba ? 0.25 : 0.36)
        let aCenter = CGPoint(x: w - margin - 12 - button / 2, y: midY - button * tilt)
        a = Self.square(center: aCenter, side: button)
        b = Self.square(center: CGPoint(x: aCenter.x - button * 1.25, y: midY + button * tilt), side: button)
        placeDiamond()

        select = Self.pill(center: CGPoint(x: menu.midX, y: startSelectY), width: key.width, height: key.height)
        start = Self.pill(center: CGPoint(x: home.midX, y: startSelectY), width: key.width, height: key.height)

        // Speaker in the bottom-right corner, only if it doesn't run into a key.
        // (The original's slots are drawn tilted, reaching ~9 pt past this box, so it sits clear of the edge.)
        let speakerRect = CGRect(x: w - margin - 92, y: area.maxY - 74, width: 84, height: 58)
        let keys = [a, b, x, y, start, select].map { $0.insetBy(dx: -6, dy: -6) }
        speaker = hasFaceDiamond || keys.contains { $0.intersects(speakerRect) } ? .zero : speakerRect
    }

    // MARK: Landscape

    private mutating func layoutLandscape(size: CGSize, insets: UIEdgeInsets, aspect: CGFloat) {
        let w = size.width, h = size.height
        // The same margin on both sides (the larger, so a camera cut-out on either side
        // stays clear), so the d-pad and A/B sit the same distance in from their corners.
        // The open foldable reports an inset down one side with nothing cut out there, so
        // its controls sit near both edges.
        let sideInset = Self.isOpenFoldable(size: size) ? 0 : max(insets.left, insets.right)
        let left = max(sideInset, 10), right = left
        let controlTop = max(insets.top, 6), bottom = h - max(insets.bottom, 8)
        // Roomy landscape (an open foldable): the screen's frame runs up to the top
        // edge of the display (nothing is cut out there), and the wordmark sits
        // under the screen with Select and Start below it.
        let roomy = h >= 560 && insets.top == 0
        let top = roomy ? 0 : controlTop
        let corner = Self.displayCornerRadius(size: size, insets: insets)

        // Controls around the edges first; the screen is then fitted between them.
        // The open foldable keeps them a size smaller, so the game gets the room.
        let trim: CGFloat = Self.isOpenFoldable(size: size) ? Self.openLandscapeTrim : 1
        // On a phone the Game Boy family's Select and Start go beside the screen (over the
        // d-pad and A/B) so the screen gets the display's height; the GBA's wide screen also
        // takes a little from its controls.
        let phoneSides = !roomy && Self.isRegularPhone(size: size) && !hasFaceDiamond
        let gbaPhone = phoneSides && hasShoulders
        let dpadSide = (min(h * (gbaPhone ? 0.32 : 0.36), 180) * trim).rounded()
        let button = (min(h * (gbaPhone ? 0.15 : 0.17), 80) * trim).rounded()
        let shoulderWidth: CGFloat = ((gbaPhone ? 110 : 130) * trim).rounded()
        let gap: CGFloat = 10

        displaySize = size
        displayCorner = corner
        let shoulderHeight: CGFloat = hasShoulders ? (40 * trim).rounded() : 0
        // GBA on a short (phone) display: plain L and R up top, level, just below the
        // display's rounded corners. On a roomy one they go down by the d-pad and A/B (below).
        // GBA on a phone: down by the d-pad and A/B too, beside the screen (placed below).
        let phoneLowShoulders = hasShoulders && roundStartSelect && !roomy && Self.isRegularPhone(size: size)
        // The pad on a phone: Menu and Home up in the corner, L and R just below them.
        let padPhoneShoulders = hasShoulders && hasFaceDiamond && !roomy && Self.isRegularPhone(size: size)
        let topShoulders = hasShoulders && !roomy && !phoneLowShoulders && !padPhoneShoulders
        if topShoulders {
            let y = max(controlTop, corner)
            l = CGRect(x: left, y: y, width: shoulderWidth, height: shoulderHeight)
            r = CGRect(x: w - right - shoulderWidth, y: y, width: shoulderWidth, height: shoulderHeight)
        }
        // Menu key in the top-right corner (under R when R is up there), kept clear of
        // the display's rounded corner, with its label below.
        let menuHeight: CGFloat = 26
        let menuStart = topShoulders
            ? Self.pill(center: CGPoint(x: r.midX, y: r.maxY + 24 + menuHeight / 2), width: 52, height: menuHeight)
            : Self.pill(center: CGPoint(x: w - right - 14 - 26, y: controlTop + 6 + menuHeight / 2), width: 52, height: menuHeight)
        menu = Self.insideCorners(menuStart, size: size, radius: corner)
        menuLabel = CGRect(x: menu.midX - 30, y: menu.maxY + 3, width: 60, height: 14)
        // Home under it, with its own label.
        home = Self.pill(center: CGPoint(x: menu.midX, y: menuLabel.maxY + 8 + menuHeight / 2), width: 52, height: menuHeight)
        homeLabel = CGRect(x: home.midX - 30, y: home.maxY + 3, width: 60, height: 14)
        if padPhoneShoulders {
            let y = homeLabel.maxY + gap
            l = CGRect(x: left, y: y, width: shoulderWidth, height: shoulderHeight)
            r = CGRect(x: w - right - shoulderWidth, y: y, width: shoulderWidth, height: shoulderHeight)
        }

        // Bottom-left: d-pad. Bottom-right: A and B.
        dpad = Self.square(center: CGPoint(x: left + 14 + dpadSide / 2, y: bottom - 16 - dpadSide / 2), side: dpadSide)
        // B's bottom lines up with the d-pad's, and A sits as far in from the side.
        let aCenter = CGPoint(x: w - right - 14 - button / 2, y: bottom - 16 - button)
        a = Self.square(center: aCenter, side: button)
        b = Self.square(center: CGPoint(x: aCenter.x - button * 1.22, y: aCenter.y + button * 0.5), side: button)
        // The d-pad's centre level with the middle of A and B.
        var levelKeys = [a, b]
        Self.levelDpad(&dpad, with: &levelKeys, maxBottom: bottom - 4)
        (a, b) = (levelKeys[0], levelKeys[1])
        placeDiamond()

        // GBA on a roomy display: L just above the d-pad and R just above A and B, level
        // with each other, below the bottom of the game screen (which is kept above them).
        let lowShoulders = hasShoulders && roomy
        let shoulderTop = min(dpad.minY, a.minY, b.minY, hasFaceDiamond ? x.minY : .infinity) - gap - shoulderHeight
        if lowShoulders {
            l = CGRect(x: left, y: shoulderTop, width: shoulderWidth, height: shoulderHeight)
            r = CGRect(x: w - right - shoulderWidth, y: shoulderTop, width: shoulderWidth, height: shoulderHeight)
        }
        if phoneLowShoulders {
            l = CGRect(x: left, y: 0, width: shoulderWidth, height: shoulderHeight)
            r = CGRect(x: w - right - shoulderWidth, y: 0, width: shoulderWidth, height: shoulderHeight)
            dropShouldersToControls(top: homeLabel.maxY + gap)
        }

        // Power light top-left (with its lens), clear of the rounded corner.
        let ledStart = CGRect(x: left + 16, y: topShoulders ? l.maxY + 16 : controlTop + 14, width: 7, height: 7)
        let ledLens = Self.insideCorners(ledStart.insetBy(dx: -4, dy: -4), size: size, radius: corner)
        let ledRect = ledLens.insetBy(dx: 4, dy: 4)

        // Speaker above A and B, centred over the pair.
        let bandTop = homeLabel.maxY + 10
        let speakerSize = CGSize(width: 84, height: 58)
        let speakerRect = CGRect(x: (a.midX + b.midX) / 2 - speakerSize.width / 2,
                                 y: bandTop + max((a.minY - 10 - bandTop - speakerSize.height) / 2, 0),
                                 width: speakerSize.width, height: speakerSize.height)

        // The screen, in a black frame, centred left to right.
        let border: CGFloat = 10
        let keyWidth: CGFloat = roundStartSelect ? 24 : 56
        let keyHeight: CGFloat = roundStartSelect ? 24 : 20
        let wordmarkWidth: CGFloat = 118
        struct Placement { var screen, bezel, wordmark, select, start: CGRect }
        // Beside the screen: Select over the d-pad and Start over A and B, level, their
        // names under them, clear of whatever sits under them.
        let sideKeyY = min(hasShoulders ? l.minY : dpad.minY, hasShoulders ? r.minY : min(a.minY, b.minY))
            - gap - 17 - keyHeight / 2
        func place(width screenWidth: CGFloat) -> Placement {
            let screenHeight = screenWidth / aspect
            let screen = CGRect(x: (w - screenWidth) / 2, y: top + border, width: screenWidth, height: screenHeight)
            let bezel = screen.insetBy(dx: -border, dy: -border)
            var wordmark = CGRect.zero
            let rowY: CGFloat, offset: CGFloat
            if phoneSides {
                let select = Self.pill(center: CGPoint(x: dpad.midX, y: sideKeyY), width: keyWidth, height: keyHeight)
                let start = Self.pill(center: CGPoint(x: (a.midX + b.midX) / 2, y: sideKeyY), width: keyWidth, height: keyHeight)
                return Placement(screen: screen, bezel: bezel, wordmark: .zero, select: select, start: start)
            } else if roomy {
                // PocketPlay, then Select and Start side by side below it.
                wordmark = CGRect(x: w / 2 - wordmarkWidth / 2, y: bezel.maxY + 8, width: wordmarkWidth, height: 20)
                rowY = wordmark.maxY + 10 + keyHeight / 2
                offset = roundStartSelect ? 30 : 12 + keyWidth / 2
            } else {
                // Select | PocketPlay | Start in one row; no wordmark if it's too narrow.
                rowY = bezel.maxY + 6 + 12
                if bezel.width >= 2 * keyWidth + wordmarkWidth + 28 {
                    wordmark = CGRect(x: w / 2 - wordmarkWidth / 2, y: rowY - 10, width: wordmarkWidth, height: 20)
                    offset = wordmarkWidth / 2 + 14 + keyWidth / 2
                } else {
                    offset = 12 + keyWidth / 2
                }
            }
            let select = Self.pill(center: CGPoint(x: w / 2 - offset, y: rowY), width: keyWidth, height: keyHeight)
            let start = Self.pill(center: CGPoint(x: w / 2 + offset, y: rowY), width: keyWidth, height: keyHeight)
            return Placement(screen: screen, bezel: bezel, wordmark: wordmark, select: select, start: start)
        }
        // Everything the screen and the keys under it must stay clear of.
        let obstacles = [dpad, a, b, x, y, l, r, menu.union(menuLabel).union(home).union(homeLabel),
                         hasFaceDiamond ? .zero : ledLens, hasFaceDiamond ? .zero : speakerRect]
            .filter { !$0.isEmpty }.map { $0.insetBy(dx: -gap, dy: -gap) }
        func fits(_ p: Placement) -> Bool {
            if phoneSides {
                let keys = [p.select, p.start].map { $0.union(CGRect(x: $0.minX, y: $0.maxY, width: 1, height: 17)).insetBy(dx: -8, dy: 0) }
                return p.bezel.minX >= left && p.bezel.maxX <= w - right && p.bezel.minY >= 2 && p.bezel.maxY <= h - 2
                    && !keys.contains { $0.intersects(p.bezel) }
                    && !obstacles.contains { $0.intersects(p.bezel) }
            }
            // Start/Select labels hang 17 pt below their keys.
            let parts = [p.bezel, p.wordmark, p.select.union(p.start).insetBy(dx: -24, dy: 0)
                            .union(CGRect(x: p.select.minX, y: p.select.maxY, width: 1, height: 17))]
                .filter { !$0.isEmpty }
            // The keys stay above the home indicator (their labels may run into its strip).
            return p.bezel.minX >= left && p.bezel.maxX <= w - right
                && p.select.maxY + 17 <= h - 2 && p.select.maxY <= h - insets.bottom
                && (!lowShoulders || p.screen.maxY <= shoulderTop)
                && !parts.contains { part in obstacles.contains { $0.intersects(part) } }
        }

        // Start beside the control columns (as large as fits between them, never overlapping),
        // then let it grow wider where nothing beside it is in the way.
        let leftColumn = left + 14 + max(dpadSide, hasShoulders ? shoulderWidth : 0) + gap
        let rightColumn = right + 14 + max(hasFaceDiamond ? dpadSide * 1.04 : button * 2.22,
                                           hasShoulders ? shoulderWidth : 52) + gap
        let column = max(leftColumn, rightColumn)
        let below: CGFloat = roomy ? 8 + 20 + 10 + keyHeight : 6 + 24
        let maxHeight = phoneSides ? h - 4 - 2 * border : bottom - top - 2 * border - below
        var width = min(w - 2 * column - 2 * border, maxHeight * aspect)
        while width + 1 <= maxHeight * aspect, fits(place(width: width + 1)) { width += 1 }
        var placement = place(width: width)
        if phoneSides {
            // The screen in the middle of the display, top to bottom.
            let shift = (h - placement.bezel.height) / 2 - placement.bezel.minY
            placement.screen.origin.y += shift; placement.bezel.origin.y += shift
        } else if !roomy {
            // Centre the screen and the row under it as one block, as before.
            let block = placement.select.maxY - placement.bezel.minY
            let shift = max((bottom - top - block) / 2, 0)
            placement = place(width: width)
            placement.screen.origin.y += shift; placement.bezel.origin.y += shift
            placement.wordmark.origin.y += placement.wordmark.isEmpty ? 0 : shift
            placement.select.origin.y += shift; placement.start.origin.y += shift
        }
        screen = placement.screen
        bezel = placement.bezel
        wordmark = placement.wordmark
        select = placement.select
        start = placement.start
        blackBezel = true

        // The shoulders reach in until they meet the screen's frame.
        if hasShoulders {
            let touch: CGFloat = 4
            let lRight = max(l.maxX, bezel.minX - touch)
            l = CGRect(x: l.minX, y: l.minY, width: lRight - l.minX, height: l.height)
            let rLeft = min(r.minX, bezel.maxX + touch)
            r = CGRect(x: rLeft, y: r.minY, width: r.maxX - rLeft, height: r.height)
        }

        // Console details in the side columns, only where they clear the screen and controls.
        let keys = [a, b, x, y, start, select, dpad, l, r, menu.union(menuLabel).union(home).union(homeLabel)].filter { !$0.isEmpty }.map { $0.insetBy(dx: -8, dy: -8) }
        let frame = bezel.insetBy(dx: -8, dy: -8)
        let clear = { (rect: CGRect) in
            !rect.intersects(frame) && !keys.contains { $0.intersects(rect) }
                && rect.minX >= left && rect.maxX <= w - right && rect.minY >= controlTop
        }
        // The pad has neither a speaker nor a power light.
        speaker = !hasFaceDiamond && clear(speakerRect) ? speakerRect : .zero
        led = !hasFaceDiamond && clear(ledLens) ? ledRect : .zero
        stripes = .zero
        if !led.isEmpty {
            let stripeEnd = min(bezel.minX - 14, dpad.maxX)
            let stripeRect = CGRect(x: led.maxX + 10, y: led.minY - 1, width: stripeEnd - led.maxX - 10, height: 8)
            stripes = stripeRect.width > 30 && clear(stripeRect) ? stripeRect : .zero
        }
    }

    // MARK: Compact landscape (folded foldable on its side)

    private mutating func layoutCompactLandscape(size: CGSize, insets: UIEdgeInsets, aspect: CGFloat) {
        let w = size.width, h = size.height
        let corner = Self.displayCornerRadius(size: size, insets: insets)
        displaySize = size
        displayCorner = corner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        // The d-pad and A/B hug their corners, the same distance in on both sides. The
        // folded foldable's camera is a small hole in one corner (not the whole side iOS
        // reports), so only that spot is kept clear.
        let camera = Self.coverCamera(size: size, insets: insets)
        let sideMargin = camera == nil ? max(insets.left, insets.right, 10) : 10
        let left = sideMargin, right = w - sideMargin
        // The screen's frame runs up to the top edge when nothing is cut out there.
        let top = insets.top > 0 ? insets.top : 0, bottom = h - max(insets.bottom, 8)

        // Compact controls along the bottom, leaving the height to the screen.
        let dpadSide = min(h * 0.23, 110)
        let button = min(h * 0.12, 56)
        let band = max(dpadSide + 22, button * 1.6 + 24)
        // A and B mirror the d-pad: same distance in from the side and up from the bottom.
        let edge: CGFloat = 8, lift: CGFloat = 10
        dpad = inside(Self.square(center: CGPoint(x: left + edge + dpadSide / 2, y: bottom - lift - dpadSide / 2), side: dpadSide))
        let aCenter = CGPoint(x: right - edge - button / 2, y: bottom - lift - button)
        a = inside(Self.square(center: aCenter, side: button))
        // The Game Boy and Game Boy Color: Select and Start go over the d-pad and A/B, and B
        // tucks in under A, so the screen gets the middle of the display down to its bottom.
        let sideKeys = !hasShoulders && !hasFaceDiamond
        b = Self.square(center: CGPoint(x: a.midX - button * (sideKeys ? 0.95 : 1.2), y: a.midY + button * 0.5), side: button)
        // The d-pad's centre level with the middle of A and B.
        var levelKeys = [a, b]
        Self.levelDpad(&dpad, with: &levelKeys, maxBottom: bottom - 4)
        (a, b) = (levelKeys[0], levelKeys[1])
        if let camera {
            // Lift a cluster that would sit over the camera until it's clear.
            while [a, b].contains(where: { $0.intersects(camera) }) { a.origin.y -= 1; b.origin.y -= 1 }
            while dpad.intersects(camera) { dpad.origin.y -= 1 }
        }
        placeDiamond(camera: camera)

        // The screen, in a black frame, centred above them.
        let border: CGFloat = 10
        let maxHeight = sideKeys ? h - 4 - top - 2 * border : bottom - band - top - 2 * border
        var screenHeight = maxHeight, screenWidth = screenHeight * aspect
        let maxWidth = right - left - 2 * border
        if screenWidth > maxWidth {
            screenWidth = maxWidth
            screenHeight = screenWidth / aspect
        }
        // GBA: L just above the d-pad and R just above A and B, in the bottom corners
        // under the game window.
        let shoulderHeight: CGFloat = 30, shoulderWidth: CGFloat = 104
        // Both at the same height, just above the taller of the two.
        let shoulderY = min(dpad.minY, a.minY, b.minY, hasFaceDiamond ? x.minY : .infinity) - 8 - shoulderHeight
        let lShoulder = inside(CGRect(x: left, y: shoulderY, width: shoulderWidth, height: shoulderHeight))
        let rShoulder = inside(CGRect(x: right - shoulderWidth, y: shoulderY, width: shoulderWidth, height: shoulderHeight))

        // Then taller, down between the d-pad and the buttons, while it clears them,
        // leaves room for the keys under it and (GBA) for L and R beside it.
        // Menu in the top-right corner with Home under it, each labelled, as when open.
        let menuHeight: CGFloat = 26
        menu = inside(Self.pill(center: CGPoint(x: right - 14 - 26, y: max(top, 6) + 6 + menuHeight / 2), width: 52, height: menuHeight))
        menuLabel = CGRect(x: menu.midX - 30, y: menu.maxY + 3, width: 60, height: 14)
        home = Self.pill(center: CGPoint(x: menu.midX, y: menuLabel.maxY + 8 + menuHeight / 2), width: 52, height: menuHeight)
        homeLabel = CGRect(x: home.midX - 30, y: home.maxY + 3, width: 60, height: 14)
        let menuColumn = menu.union(menuLabel).union(home).union(homeLabel)

        let clearOf = ([dpad, a, b, x, y, menuColumn].filter { !$0.isEmpty } + (hasShoulders ? [lShoulder, rShoulder] : [])).map { $0.insetBy(dx: -8, dy: -8) }
        func frame(height: CGFloat) -> CGRect {
            let width = height * aspect
            return CGRect(x: (w - width) / 2, y: top + border, width: width, height: height).insetBy(dx: -border, dy: -border)
        }
        // Select and Start over the d-pad and A/B (Game Boy family), names under them.
        let pillWidth: CGFloat = 56, pillHeight: CGFloat = 20
        let sideY = min(dpad.minY, a.minY) - 10 - 17 - pillHeight / 2
        let sideSelect = Self.pill(center: CGPoint(x: dpad.midX, y: sideY), width: pillWidth, height: pillHeight)
        let sideStart = Self.pill(center: CGPoint(x: (a.midX + b.midX) / 2, y: sideY), width: pillWidth, height: pillHeight)
        let sideKeyAreas = sideKeys ? [sideSelect, sideStart].map { $0.union(CGRect(x: $0.minX, y: $0.maxY, width: 1, height: 17)).insetBy(dx: -8, dy: -4) } : []
        func fits(_ height: CGFloat) -> Bool {
            let candidate = frame(height: height)
            // Clear of the camera.
            return height * aspect <= maxWidth
                && candidate.minX >= left && candidate.maxX <= right
                && !(camera?.intersects(candidate) ?? false)
                && (sideKeys ? candidate.maxY <= h - 4 && !sideKeyAreas.contains { $0.intersects(candidate) }
                             : candidate.maxY + 70 <= bottom)
                && !clearOf.contains { $0.intersects(candidate) }
        }
        while !fits(screenHeight), screenHeight > 60 {
            screenHeight -= 1
        }
        while fits(screenHeight + 1) {
            screenHeight += 1
        }
        screenWidth = screenHeight * aspect
        screen = CGRect(x: (w - screenWidth) / 2, y: top + border, width: screenWidth, height: screenHeight)
        bezel = screen.insetBy(dx: -border, dy: -border)
        blackBezel = true

        // Between the d-pad and the buttons: the wordmark, then Select and Start.
        let midX = w / 2
        wordmark = CGRect(x: midX - 59, y: bezel.maxY + 4, width: 118, height: 20)
        let pillY = max(wordmark.maxY + 18, bottom - 27)
        if sideKeys {
            // The wordmark only if there's room under the screen.
            if wordmark.maxY > h - 4 { wordmark = .zero }
            select = sideSelect
            start = sideStart
        } else if roundStartSelect {
            select = Self.square(center: CGPoint(x: midX - 30, y: pillY), side: 24)
            start = Self.square(center: CGPoint(x: midX + 30, y: pillY), side: 24)
        } else {
            select = Self.pill(center: CGPoint(x: midX - 40, y: pillY), width: 56, height: 20)
            start = Self.pill(center: CGPoint(x: midX + 40, y: pillY), width: 56, height: 20)
        }

        if hasShoulders { (l, r) = (lShoulder, rShoulder) }

        // Power light beside the screen on the left, if there's room.
        let ledStart = CGRect(x: left + 16, y: max(top, 6) + 14, width: 7, height: 7)
        let lens = inside(ledStart.insetBy(dx: -4, dy: -4))
        let keys = ([dpad, a, b, x, y, l, r, menu, home, select, start] + [camera ?? .zero]).filter { !$0.isEmpty }.map { $0.insetBy(dx: -6, dy: -6) }
        let blocked = hasFaceDiamond || lens.intersects(bezel.insetBy(dx: -8, dy: -8)) || keys.contains { $0.intersects(lens) }
        led = blocked ? .zero : lens.insetBy(dx: 4, dy: 4)
    }

    // MARK: Full-screen landscape

    private mutating func layoutOverlay(size: CGSize, insets: UIEdgeInsets, aspect: CGFloat) {
        let w = size.width, h = size.height
        overlay = true
        displaySize = size
        let corner = Self.displayCornerRadius(size: size, insets: insets)
        displayCorner = corner

        // The game as large as fits clear of any side cut-outs, centred on the whole
        // display (so an inset on one side only doesn't pull it off centre), black around it.
        // The folded foldable's camera is only a small hole in a corner, not the whole side
        // iOS reports, so there the game keeps just clear of the rounded corners and the
        // camera sits over its corner, as on any punch-hole phone.
        let camera = Self.coverCamera(size: size, insets: insets)
        screen = Self.fit(aspect, in: Self.gameRoom(size: size, insets: insets))

        let sideMargin = (camera == nil && !Self.isOpenFoldable(size: size) ? max(insets.left, insets.right, 10) : 10) + 12
        let left = sideMargin, right = w - sideMargin
        let top = max(insets.top, 6) + 6, bottom = h - max(insets.bottom, 8) - 6
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }

        // Bottom-right: A above and right, B below and left, and A+B in the corner under A.
        let button = min(h * 0.16, 76)
        let abSide = (button * 0.6).rounded()
        ab = inside(Self.square(center: CGPoint(x: right - button / 2, y: bottom - abSide / 2), side: abSide))
        a = Self.square(center: CGPoint(x: ab.midX, y: ab.minY - 10 - button / 2), side: button)
        b = Self.square(center: CGPoint(x: a.midX - button * 1.2, y: a.midY + button * 0.5), side: button)
        // Lifted (with the d-pad, so both stay level) if it would sit over the folded
        // foldable's camera.
        var lift: CGFloat = 0
        if let camera {
            while [ab, a, b].contains(where: { $0.offsetBy(dx: 0, dy: -lift).intersects(camera) }) { lift += 1 }
            ab.origin.y -= lift; a.origin.y -= lift; b.origin.y -= lift
        }

        // L and R (GBA) level with each other, just above A; the d-pad fits under L.
        let shoulder = CGSize(width: 120, height: 36)
        var shoulderY = a.minY - 22 - shoulder.height
        var dpadSide = min(h * 0.34, 170)
        if hasShoulders { dpadSide = min(dpadSide, bottom - lift - (shoulderY + shoulder.height + 8)) }
        dpad = inside(Self.square(center: CGPoint(x: left + dpadSide / 2, y: bottom - lift - dpadSide / 2), side: dpadSide))
        // The d-pad's centre level with the middle of A, B and A+B.
        var levelKeys = [a, b, ab]
        Self.levelDpad(&dpad, with: &levelKeys, maxBottom: h - max(insets.bottom, 8) - 2)
        (a, b, ab) = (levelKeys[0], levelKeys[1], levelKeys[2])
        if hasFaceDiamond {
            // Four keys need no A+B key.
            ab = .zero
            placeDiamond(camera: camera)
        }
        shoulderY = min(a.minY, hasFaceDiamond ? min(x.minY, dpad.minY) : a.minY) - 22 - shoulder.height
        if hasShoulders {
            l = inside(CGRect(x: left, y: shoulderY, width: shoulder.width, height: shoulder.height))
            r = inside(CGRect(x: right - shoulder.width, y: shoulderY, width: shoulder.width, height: shoulder.height))
            if Self.isRegularPhone(size: size) {
                dropShouldersToControls(top: max(insets.top, 6))
                (l, r) = (inside(l), inside(r))
            }
        }

        // Select and Start at the bottom centre, the menu at the top centre.
        let pill = CGSize(width: 64, height: 24)
        select = Self.pill(center: CGPoint(x: w / 2 - pill.width / 2 - 8, y: bottom - pill.height / 2), width: pill.width, height: pill.height)
        start = Self.pill(center: CGPoint(x: w / 2 + pill.width / 2 + 8, y: bottom - pill.height / 2), width: pill.width, height: pill.height)
        menu = Self.pill(center: CGPoint(x: w / 2 - 36, y: top + 12), width: 64, height: 24)
        home = Self.pill(center: CGPoint(x: w / 2 + 36, y: top + 12), width: 64, height: 24)
        blackBezel = true
    }

    /// Stretch to Fill: the picture takes the whole room clear of the island, whatever its shape.
    mutating func stretchToRoom(size: CGSize, insets: UIEdgeInsets) {
        screen = Self.gameRoom(size: size, insets: insets)
        if !bezel.isEmpty { bezel = screen }
        stretched = true
    }

    /// Full-Screen sideways, DS and 3DS: the two screens side by side, as large as fits, the
    /// touch screen on the left (under the d-pad's edge) and the top screen on the right
    /// (under A/B/X/Y), so the keys cover as little of the touch screen as they can. A touch
    /// that starts on a key is that key; anywhere else on the touch screen goes to the game.
    mutating func placeScreensSideBySide(size: CGSize, insets: UIEdgeInsets, threeDS: Bool) {
        let room = Self.gameRoom(size: size, insets: insets)
        let topAspect = Self.topScreenAspect(threeDS: threeDS), lowerAspect: CGFloat = 4.0 / 3.0
        let gap = Self.controllerOnlyScreenGap
        let s = min(room.height, (room.width - gap) / (topAspect + lowerAspect))
        let width = s * (topAspect + lowerAspect) + gap
        let x0 = size.width / 2 - width / 2, y0 = size.height / 2 - s / 2
        lowerScreen = CGRect(x: x0, y: y0, width: s * lowerAspect, height: s)
        upperScreen = CGRect(x: lowerScreen.maxX + gap, y: y0, width: s * topAspect, height: s)
        upperBezel = upperScreen
        lowerBezel = lowerScreen
        screen = upperScreen.union(lowerScreen)
        bezel = screen
    }

    /// The pad's A, B, X and Y as a diamond the d-pad's size, mirroring the d-pad
    /// across the display, lifted (with the d-pad) clear of a camera.
    mutating func placeDiamond(camera: CGRect? = nil) {
        guard hasFaceDiamond, !dpad.isEmpty else { return }
        let side = dpad.width
        // As wide and tall as the d-pad, so it sits as far in from its edge.
        let key = side * 0.36
        let reach = side * 0.32
        var centre = CGPoint(x: size.width - dpad.midX, y: dpad.midY)
        func place() {
            a = Self.square(center: CGPoint(x: centre.x + reach, y: centre.y), side: key)
            b = Self.square(center: CGPoint(x: centre.x, y: centre.y + reach), side: key)
            x = Self.square(center: CGPoint(x: centre.x, y: centre.y - reach), side: key)
            y = Self.square(center: CGPoint(x: centre.x - reach, y: centre.y), side: key)
        }
        place()
        if let camera {
            var lift: CGFloat = 0
            while [a, b, x, y].contains(where: { $0.intersects(camera) }), lift < size.height / 2 {
                centre.y -= 1; lift += 1; place()
            }
            dpad.origin.y -= lift
        }
    }

    /// The centre of the four face keys.
    var diamondCentre: CGPoint { CGPoint(x: x.midX, y: y.midY) }

    /// Lines the d-pad's centre up with the middle of the A/B keys: the d-pad moves down
    /// (its bottom no lower than `maxBottom`) and, if that isn't far enough, the keys move up.
    static func levelDpad(_ dpad: inout CGRect, with keys: inout [CGRect], maxBottom: CGFloat) {
        let cluster = keys.filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
        guard !cluster.isNull, !dpad.isEmpty else { return }
        let needed = cluster.midY - dpad.midY
        guard needed > 0 else { return }
        let down = max(min(needed, maxBottom - dpad.maxY), 0)
        dpad.origin.y += down
        let up = needed - down
        for i in keys.indices where !keys[i].isEmpty { keys[i].origin.y -= up }
    }

    /// The unfolded foldable's big display. iOS reports an 84 pt inset down one side of it
    /// (measured in a game, status bar hidden) though nothing is cut out there.
    static func isOpenFoldable(size: CGSize) -> Bool {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        return short >= 600 && short < 700 && short / long > 0.6
    }

    /// The folded foldable's front camera, with a few points of room around it, or nil on
    /// other displays. iOS reports it only as an inset along one whole side (84 pt), but it is
    /// a small hole in one corner: measured in the simulator, 36 pt across, its centre 48 pt
    /// in from both edges. Upright it is top-right; on its side it is top-left when the inset
    /// is on the left and bottom-right when it's on the right.
    static func coverCamera(size: CGSize, insets: UIEdgeInsets) -> CGRect? {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        guard short >= 440, short < 560, short / long > 0.6, insets.top == 0,
              (insets.left > 0) != (insets.right > 0) else { return nil }
        let fromEdge: CGFloat = 48, radius: CGFloat = 18 + 4
        let onLeft = insets.left > 0
        let center: CGPoint
        if size.width > size.height {
            center = onLeft ? CGPoint(x: fromEdge, y: fromEdge) : CGPoint(x: size.width - fromEdge, y: size.height - fromEdge)
        } else {
            center = onLeft ? CGPoint(x: fromEdge, y: size.height - fromEdge) : CGPoint(x: size.width - fromEdge, y: fromEdge)
        }
        return CGRect(x: center.x - radius, y: center.y - radius, width: 2 * radius, height: 2 * radius)
    }

    /// Roughly how rounded this display's corners are: measured on the foldable,
    /// scaled from a 393 pt-wide iPhone on other Face ID iPhones, square on home-button ones.
    static func displayCornerRadius(size: CGSize, insets: UIEdgeInsets) -> CGFloat {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        if short >= 440 && short / long > 0.6 { return foldableDisplayCornerRadius }
        let homeIndicator = insets.bottom > 0 || insets.left > 0 || insets.right > 0
        return homeIndicator ? (55 * short / 393).rounded() : 0
    }

    /// Moves a rect in from any rounded display corner it pokes into, so it sits
    /// at least `margin` inside the curve.
    static func insideCorners(_ rect: CGRect, size: CGSize, radius: CGFloat, margin: CGFloat = 10) -> CGRect {
        guard radius > 0 else { return rect }
        var rect = rect
        let corners = [CGPoint(x: 0, y: 0), CGPoint(x: size.width, y: 0),
                       CGPoint(x: 0, y: size.height), CGPoint(x: size.width, y: size.height)]
        for display in corners {
            let leftSide = display.x == 0, topSide = display.y == 0
            // The arc's centre, and the rect's point nearest this corner.
            let centre = CGPoint(x: leftSide ? radius : size.width - radius, y: topSide ? radius : size.height - radius)
            let point = CGPoint(x: leftSide ? rect.minX : rect.maxX, y: topSide ? rect.minY : rect.maxY)
            let inCornerBox = (leftSide ? point.x < centre.x : point.x > centre.x)
                && (topSide ? point.y < centre.y : point.y > centre.y)
            guard inCornerBox else { continue }
            let dx = centre.x - point.x, dy = centre.y - point.y
            let distance = (dx * dx + dy * dy).squareRoot()
            let excess = distance - (radius - margin)
            guard excess > 0, distance > 0 else { continue }
            rect = rect.offsetBy(dx: dx / distance * excess, dy: dy / distance * excess)
        }
        return rect
    }
}

// MARK: - SwiftUI wrapper

struct ControllerSkin: UIViewRepresentable {
    let layout: SkinLayout
    let style: SkinStyle
    let input: InputState
    var onHome: () -> Void = {}
    /// Any touch at all (brings the faded Menu key back when a controller is in use).
    var onTouch: () -> Void = {}
    let onMenu: () -> Void

    func makeUIView(context: Context) -> SkinView {
        let view = SkinView(style: style)
        view.input = input
        view.onMenu = onMenu
        view.onHome = onHome
        view.onTouch = onTouch
        view.layout = layout
        return view
    }

    func updateUIView(_ view: SkinView, context: Context) {
        view.input = input
        view.onMenu = onMenu
        view.onHome = onHome
        view.onTouch = onTouch
        view.style = style
        view.layout = layout
    }
}

// MARK: - Drawing and touch handling

/// The circle pad is drawn in two parts: the well, in the skin, and the cap, in a layer of
/// its own over it that follows the thumb.
enum CirclePadPart { case well, cap, both }

/// The circle pad's cap: drawn once, then slid about by the thumb and sprung back.
final class CircleNubView: UIView {
    weak var skin: SkinView?
    /// Room round the pad for the cap's shadow.
    static let margin: CGFloat = 8

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    override func draw(_ rect: CGRect) {
        guard let skin, let ctx = UIGraphicsGetCurrentContext() else { return }
        skin.drawCircleCap(ctx, in: bounds.insetBy(dx: Self.margin, dy: Self.margin))
    }
}

final class SkinView: UIView {
    var input: InputState?
    var onMenu: (() -> Void)?
    var onHome: (() -> Void)?
    var onTouch: (() -> Void)?
    var layout = SkinLayout() { didSet { setNeedsDisplay(); placeNub() } }
    var style: SkinStyle { didSet { setNeedsDisplay(); nub.setNeedsDisplay() } }

    /// The circle pad's cap, over the skin.
    private let nub = CircleNubView(frame: .zero)

    /// How far the cap travels from the middle at full tilt.
    var nubTravel: CGFloat { layout.circlePad.width * (layout.dsLook == .compact ? 0.16 : 0.12) }

    private func placeNub() {
        let pad = layout.circlePad
        nub.isHidden = pad.isEmpty || layout.controllerOnly
        guard !pad.isEmpty else { return }
        let frame = pad.insetBy(dx: -CircleNubView.margin, dy: -CircleNubView.margin)
        if nub.bounds.size != frame.size || nub.center != CGPoint(x: frame.midX, y: frame.midY) {
            nub.transform = .identity
            nub.frame = frame
        }
        nub.alpha = layout.controlOpacity
        nub.setNeedsDisplay()
    }

    /// For a still picture of the skin (previews): the cap at rest, where the nub view would be.
    func drawCircleCapAtRest() {
        guard !layout.circlePad.isEmpty, !layout.controllerOnly, let ctx = UIGraphicsGetCurrentContext() else { return }
        ctx.saveGState()
        ctx.setAlpha(layout.controlOpacity)
        drawCircleCap(ctx, in: layout.circlePad)
        ctx.restoreGState()
    }

    /// The cap drawn in `rect` (the pad's square in the nub's own space).
    func drawCircleCap(_ ctx: CGContext, in rect: CGRect) {
        if layout.dsLook == .compact {
            drawChunkyCirclePad(ctx, rect, DSPalette(style: style, compact: true), part: .cap)
        } else {
            drawCirclePad(ctx, rect, part: .cap)
        }
    }

    /// Slides the cap to match the analog value (up positive); springs it home at zero.
    private func moveNub(to value: SIMD2<Float>, release: Bool = false) {
        let shift = CGAffineTransform(translationX: CGFloat(value.x) * nubTravel, y: -CGFloat(value.y) * nubTravel)
        if release {
            UIView.animate(withDuration: 0.28, delay: 0, usingSpringWithDamping: 0.55, initialSpringVelocity: 0,
                           options: [.allowUserInteraction, .beginFromCurrentState]) { self.nub.transform = shift }
        } else {
            nub.transform = shift
        }
    }

    /// What each finger is on. A finger that starts on the d-pad stays on it.
    private var touchTargets: [UITouch: Set<GameButton>] = [:]
    private var dpadTouches = Set<UITouch>()
    /// The finger on the DS touch screen, if any: it acts as the stylus.
    private var stylus: UITouch?
    /// The finger on the 3DS circle pad, if any.
    private var circleTouch: UITouch?
    private var pressed = Set<GameButton>()
    private let haptics = UIImpactFeedbackGenerator(style: .light)

    init(style: SkinStyle) {
        self.style = style
        super.init(frame: .zero)
        isMultipleTouchEnabled = true
        // Transparent where the game screen shows through.
        isOpaque = false
        haptics.prepare()
        backgroundColor = .clear
        contentMode = .redraw
        isAccessibilityElement = false
        nub.skin = self
        nub.isHidden = true
        addSubview(nub)
        // The power and charge lights follow the battery.
        BatteryStatus.startMonitoring()
        for name in [UIDevice.batteryStateDidChangeNotification, UIDevice.batteryLevelDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(batteryChanged), name: name, object: nil)
        }
    }

    @objc private func batteryChanged() {
        let now = BatteryStatus.current
        guard now != shownBattery else { return }
        shownBattery = now
        setNeedsDisplay()
    }
    private var shownBattery = BatteryStatus.current

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    // MARK: Touches

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        onTouch?()
        for touch in touches {
            let point = touch.location(in: self)
            if hitRect(layout.menu, slack: 6).contains(point) {
                // A faded Menu key only comes back on the first tap.
                if !(layout.controllerOnly && layout.controlOpacity < 0.05) { onMenu?() }
                continue
            }
            if hitRect(layout.home, slack: 6).contains(point) {
                if !(layout.controllerOnly && layout.controlOpacity < 0.05) { onHome?() }
                continue
            }
            if circleTouch == nil, hitRect(layout.circlePad, slack: 14).contains(point) {
                circleTouch = touch
                let value = layout.circlePadValue(at: point)
                input?.setAnalog(value, source: .touch)
                moveNub(to: value)
                haptics.impactOccurred()
                haptics.prepare()
                continue
            }
            if hitRect(layout.dpad, slack: 16).contains(point) {
                dpadTouches.insert(touch)
            } else if stylus == nil, layout.touchScreenPixel(at: point) != nil, buttons(at: point).isEmpty {
                // On the touch screen and not on a key drawn over it: a stylus tap.
                stylus = touch
                moveStylus(to: point)
                continue
            }
            update(touch)
        }
        publish(newPress: true)
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if touch === stylus {
                moveStylus(to: touch.location(in: self))
            } else if touch === circleTouch {
                // The pad follows the thumb anywhere, held at its rim.
                let value = layout.circlePadValue(at: touch.location(in: self))
                input?.setAnalog(value, source: .touch)
                moveNub(to: value)
            } else {
                update(touch)
            }
        }
        publish(newPress: true)
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            touchTargets[touch] = nil
            dpadTouches.remove(touch)
            if touch === stylus {
                stylus = nil
                input?.touchPoint = nil
            }
            if touch === circleTouch {
                circleTouch = nil
                input?.setAnalog(.zero, source: .touch)
                moveNub(to: .zero, release: true)
            }
        }
        publish(newPress: false)
    }

    /// The stylus stays down while the finger slides, held at the screen's edge if it leaves it.
    private func moveStylus(to point: CGPoint) {
        let rect = layout.touchScreen
        guard !rect.isEmpty else { return }
        let clamped = CGPoint(x: min(max(point.x, rect.minX), rect.maxX - 0.01),
                              y: min(max(point.y, rect.minY), rect.maxY - 0.01))
        if let pixel = layout.touchScreenPixel(at: clamped) {
            input?.touchPoint = pixel
        }
    }

    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        touchesEnded(touches, with: event)
    }

    private func update(_ touch: UITouch) {
        let point = touch.location(in: self)
        if dpadTouches.contains(touch) {
            touchTargets[touch] = directions(at: point)
        } else {
            touchTargets[touch] = buttons(at: point)
        }
    }

    private func publish(newPress: Bool) {
        var now = touchTargets.values.reduce(into: Set<GameButton>()) { $0.formUnion($1) }
        // One d-pad direction at a time, even with two fingers on the pad.
        let directions: [GameButton] = [.up, .down, .left, .right]
        let held = directions.filter(now.contains)
        if held.count > 1 {
            let keep = held.first { pressed.contains($0) } ?? held[0]
            now.subtract(held.filter { $0 != keep })
        }
        // Press feedback is a light tap, not a change in the drawing.
        if newPress && !now.subtracting(pressed).isEmpty && HapticsSetting.isEnabled {
            haptics.impactOccurred()
            haptics.prepare()
        }
        pressed = now
        input?.setAll(now, source: .touch)
    }

    private func hitRect(_ rect: CGRect, slack: CGFloat) -> CGRect {
        rect.isEmpty ? .null : rect.insetBy(dx: -slack, dy: -slack)
    }

    private func buttons(at point: CGPoint) -> Set<GameButton> {
        var result = Set<GameButton>()
        // Between A and B, a thumb on the gap presses both, like on hardware.
        if hitRect(layout.a, slack: 10).contains(point) { result.insert(.a) }
        if hitRect(layout.b, slack: 10).contains(point) { result.insert(.b) }
        if layout.hasFaceDiamond {
            if hitRect(layout.x, slack: 10).contains(point) { result.insert(.x) }
            if hitRect(layout.y, slack: 10).contains(point) { result.insert(.y) }
        }
        if hitRect(layout.ab, slack: 6).contains(point) { result.formUnion([.a, .b]) }
        if hitRect(layout.start, slack: 12).contains(point) { result.insert(.start) }
        if hitRect(layout.select, slack: 12).contains(point) { result.insert(.select) }
        if layout.hasShoulders {
            if hitRect(layout.l, slack: 8).contains(point) { result.insert(.l) }
            if hitRect(layout.r, slack: 8).contains(point) { result.insert(.r) }
        }
        return result
    }

    /// One direction only: four 90° sectors around the centre, with a small dead zone.
    private func directions(at point: CGPoint) -> Set<GameButton> {
        let center = CGPoint(x: layout.dpad.midX, y: layout.dpad.midY)
        let dx = point.x - center.x, dy = point.y - center.y
        guard hypot(dx, dy) > layout.dpad.width * 0.1 else { return [] }
        let angle = atan2(-dy, dx) * 180 / .pi  // 0 = right, 90 = up
        if angle >= -45 && angle < 45 { return [.right] }
        if angle >= 45 && angle < 135 { return [.up] }
        if angle >= -135 && angle < -45 { return [.down] }
        return [.left]
    }

    // MARK: Drawing

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        if layout.overlay {
            drawOverlay(ctx)
            return
        }
        if layout.dsLook != .none {
            drawDS(ctx)
            return
        }
        if layout.phonePortrait {
            drawPhonePortrait(ctx)
            return
        }
        if layout.controllerOnly {
            drawControllerOnly(ctx)
            return
        }
        drawBody(ctx)
        drawBezel(ctx)
        drawWordmark()
        drawSpeaker(ctx)
        drawBodyDetails()
        // Controls over the screen are drawn half see-through so the game stays visible.
        if hasShellDetail {
            overScreen(ctx, layout.dpad) { drawWell(ctx, Self.crossPath(layout.dpad.insetBy(dx: -5, dy: -5), radius: 9)) }
            if layout.hasFaceDiamond {
                // One round recess holds all four keys.
                let keys = [layout.a, layout.b, layout.x, layout.y].reduce(CGRect.null) { $0.union($1) }
                let well = UIBezierPath(ovalIn: keys.insetBy(dx: -keys.width * 0.06, dy: -keys.height * 0.06))
                overScreen(ctx, keys) { drawWell(ctx, well) }
            } else {
                for key in [layout.a, layout.b] where !key.isEmpty {
                    overScreen(ctx, key) { drawWell(ctx, UIBezierPath(ovalIn: key.insetBy(dx: -5, dy: -5))) }
                }
            }
            for pill in [layout.select, layout.start] where !pill.isEmpty {
                let well = pill.insetBy(dx: -4, dy: -4)
                let path = layout.roundStartSelect ? UIBezierPath(ovalIn: well)
                                                   : UIBezierPath(roundedRect: well, cornerRadius: well.height / 2)
                // Tilted with the key it holds.
                let angle = startSelectAngle
                if angle != 0 {
                    path.apply(CGAffineTransform(translationX: -pill.midX, y: -pill.midY))
                    path.apply(CGAffineTransform(rotationAngle: angle))
                    path.apply(CGAffineTransform(translationX: pill.midX, y: pill.midY))
                }
                overScreen(ctx, pill) { drawWell(ctx, path) }
            }
        }
        overScreen(ctx, layout.dpad) { drawDPad(ctx) }
        overScreen(ctx, layout.circlePad) { drawCirclePad(ctx, layout.circlePad, part: .well) }
        if style.kind == .classic && !layout.a.union(layout.b).insetBy(dx: -10, dy: -10).intersects(layout.screen) {
            faded(ctx, layout.controlOpacity) { drawButtonWell(ctx) }
        }
        overScreen(ctx, layout.a) { drawDomeKey(ctx, layout.a, letter: "A", color: style.keyColor(.a), isPressed: false) }
        overScreen(ctx, layout.b) { drawDomeKey(ctx, layout.b, letter: "B", color: style.keyColor(.b), isPressed: false) }
        if layout.hasFaceDiamond {
            overScreen(ctx, layout.x) { drawDomeKey(ctx, layout.x, letter: "X", color: style.keyColor(.x), isPressed: false) }
            overScreen(ctx, layout.y) { drawDomeKey(ctx, layout.y, letter: "Y", color: style.keyColor(.y), isPressed: false) }
        }
        overScreen(ctx, layout.select) { drawStartSelect(ctx, layout.select, label: "SELECT", isPressed: false) }
        overScreen(ctx, layout.start) { drawStartSelect(ctx, layout.start, label: "START", isPressed: false) }
        if layout.hasShoulders {
            overScreen(ctx, layout.l) { drawShoulder(ctx, layout.l, label: "L", isPressed: false) }
            overScreen(ctx, layout.r) { drawShoulder(ctx, layout.r, label: "R", isPressed: false) }
        }
        overScreen(ctx, layout.menu) { drawMenuKey(ctx) }
        overScreen(ctx, layout.home) { drawHomeKey(ctx) }
    }

    // MARK: Controller in use

    /// Black round the game's screens, and the faded Menu key.
    private func drawControllerOnly(_ ctx: CGContext) {
        ctx.saveGState()
        let outside = UIBezierPath(rect: bounds)
        for screen in (layout.lowerScreen.isEmpty ? [layout.screen] : [layout.upperScreen, layout.lowerScreen]) {
            outside.append(UIBezierPath(rect: screen))
        }
        outside.usesEvenOddFillRule = true
        outside.addClip()
        UIColor.black.setFill()
        UIRectFill(bounds)
        ctx.restoreGState()
        guard layout.controlOpacity > 0.02, !layout.menu.isEmpty else { return }
        faded(ctx, layout.controlOpacity) {
            UIColor(white: 0.15, alpha: 0.6).setFill()
            UIBezierPath(ovalIn: layout.menu).fill()
            let ring = UIBezierPath(ovalIn: layout.menu.insetBy(dx: 0.75, dy: 0.75))
            ring.lineWidth = 1.5
            UIColor.white.withAlphaComponent(0.35).setStroke()
            ring.stroke()
            drawText("≡", in: layout.menu, size: 18, color: UIColor.white.withAlphaComponent(0.85), weight: .bold)
            if !layout.home.isEmpty {
                UIColor(white: 0.15, alpha: 0.6).setFill()
                UIBezierPath(ovalIn: layout.home).fill()
                let ring = UIBezierPath(ovalIn: layout.home.insetBy(dx: 0.75, dy: 0.75))
                ring.lineWidth = 1.5
                UIColor.white.withAlphaComponent(0.35).setStroke()
                ring.stroke()
                drawHouse(in: layout.home, color: UIColor.white.withAlphaComponent(0.85))
            }
        }
    }

    /// The house symbol, centred in a key.
    private func drawHouse(in rect: CGRect, color: UIColor) {
        let config = UIImage.SymbolConfiguration(pointSize: max(rect.width * 0.36, 9), weight: .bold)
        guard let symbol = UIImage(systemName: "house.fill", withConfiguration: config)?
            .withTintColor(color, renderingMode: .alwaysOriginal) else { return }
        symbol.draw(at: CGPoint(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2))
    }

    // MARK: Phone portrait

    /// The panel's outline: its top edge beside the notch, dipping down into the notch
    /// between the tabs, rounded where it turns.
    var phonePanelPath: UIBezierPath {
        let w = bounds.width, h = bounds.height
        let top = layout.panelTop, notch = layout.notch
        let dip = notch.height, turn = min(dip, 10), floorRound = min(dip, 10)
        let path = UIBezierPath()
        path.move(to: CGPoint(x: 0, y: top))
        path.addLine(to: CGPoint(x: notch.minX - turn, y: top))
        path.addQuadCurve(to: CGPoint(x: notch.minX, y: top + turn / 2), controlPoint: CGPoint(x: notch.minX, y: top))
        path.addLine(to: CGPoint(x: notch.minX, y: notch.maxY - floorRound))
        path.addQuadCurve(to: CGPoint(x: notch.minX + floorRound, y: notch.maxY), controlPoint: CGPoint(x: notch.minX, y: notch.maxY))
        path.addLine(to: CGPoint(x: notch.maxX - floorRound, y: notch.maxY))
        path.addQuadCurve(to: CGPoint(x: notch.maxX, y: notch.maxY - floorRound), controlPoint: CGPoint(x: notch.maxX, y: notch.maxY))
        path.addLine(to: CGPoint(x: notch.maxX, y: top + turn / 2))
        path.addQuadCurve(to: CGPoint(x: notch.maxX + turn, y: top), controlPoint: CGPoint(x: notch.maxX, y: top))
        path.addLine(to: CGPoint(x: w, y: top))
        path.addLine(to: CGPoint(x: w, y: h))
        path.addLine(to: CGPoint(x: 0, y: h))
        path.close()
        return path
    }

    /// Black round the game, and the controller panel in the skin's colour below it.
    private func drawPhonePortrait(_ ctx: CGContext) {
        ctx.saveGState()
        let outside = UIBezierPath(rect: bounds)
        outside.append(UIBezierPath(rect: layout.screen))
        outside.usesEvenOddFillRule = true
        outside.addClip()
        UIColor.black.setFill()
        UIRectFill(bounds)
        ctx.restoreGState()

        let panel = phonePanelPath
        ctx.saveGState()
        panel.addClip()
        Self.linear(ctx, colors: [style.bodyTop, style.bodyBottom],
                    from: CGPoint(x: 0, y: layout.panelTop), to: CGPoint(x: 0, y: bounds.height))
        if hasShellDetail { drawShell(ctx) }
        // A soft edge along the top.
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.10), UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: 0, y: layout.panelTop), to: CGPoint(x: 0, y: layout.notch.maxY + 14))
        ctx.restoreGState()

        // The wordmark in the notch, in a light tint of the skin on the black.
        if !layout.wordmark.isEmpty {
            let tint = Self.luminance(style.bodyTop) < 0.35 ? Self.shade(style.bodyTop, 2.2) : style.bodyTop
            drawText("POCKETPLAY", in: layout.wordmark, size: 11, color: tint.withAlphaComponent(0.9), weight: .heavy, kern: 3)
        }

        // Recesses for the d-pad and the keys.
        overScreen(ctx, layout.dpad) { drawWell(ctx, Self.crossPath(layout.dpad.insetBy(dx: -5, dy: -5), radius: 9)) }
        for key in [layout.a, layout.b, layout.x, layout.y] where !key.isEmpty {
            overScreen(ctx, key) { drawWell(ctx, UIBezierPath(ovalIn: key.insetBy(dx: -4, dy: -4))) }
        }
        for key in [layout.menu, layout.home, layout.select, layout.start] where !key.isEmpty {
            overScreen(ctx, key) { drawWell(ctx, UIBezierPath(ovalIn: key.insetBy(dx: -3, dy: -3))) }
        }

        overScreen(ctx, layout.dpad) { drawDPad(ctx) }
        overScreen(ctx, layout.a) { drawDomeKey(ctx, layout.a, letter: "A", color: style.keyColor(.a), isPressed: false) }
        overScreen(ctx, layout.b) { drawDomeKey(ctx, layout.b, letter: "B", color: style.keyColor(.b), isPressed: false) }
        if layout.hasFaceDiamond {
            overScreen(ctx, layout.x) { drawDomeKey(ctx, layout.x, letter: "X", color: style.keyColor(.x), isPressed: false) }
            overScreen(ctx, layout.y) { drawDomeKey(ctx, layout.y, letter: "Y", color: style.keyColor(.y), isPressed: false) }
        }
        overScreen(ctx, layout.select) { drawStartSelect(ctx, layout.select, label: "SELECT", isPressed: false) }
        overScreen(ctx, layout.start) { drawStartSelect(ctx, layout.start, label: "START", isPressed: false) }
        overScreen(ctx, layout.menu) {
            drawRaised(ctx, UIBezierPath(ovalIn: layout.menu), bounds: layout.menu, color: style.pill, isPressed: false)
            // A green ring marks it as the app's own key.
            let ring = UIBezierPath(ovalIn: layout.menu.insetBy(dx: 1.5, dy: 1.5))
            ring.lineWidth = 2.5
            UIColor(red: 0.30, green: 0.78, blue: 0.42, alpha: 1).setStroke()
            ring.stroke()
            drawText("MENU", in: CGRect(x: layout.menu.midX - 40, y: layout.menu.maxY + 3, width: 80, height: 14),
                     size: 10, color: style.label, weight: .bold, kern: 1)
        }
        overScreen(ctx, layout.home) {
            drawRaised(ctx, UIBezierPath(ovalIn: layout.home), bounds: layout.home, color: style.pill, isPressed: false)
            drawHouse(in: layout.home, color: UIColor.white.withAlphaComponent(0.85))
            drawText("HOME", in: CGRect(x: layout.home.midX - 40, y: layout.home.maxY + 3, width: 80, height: 14),
                     size: 10, color: style.label, weight: .bold, kern: 1)
        }
        if layout.hasShoulders {
            overScreen(ctx, layout.l) { drawPhoneTab(ctx, layout.l, label: "L", leftSide: true) }
            overScreen(ctx, layout.r) { drawPhoneTab(ctx, layout.r, label: "R", leftSide: false) }
        }
    }

    /// L or R as a tab on the panel's top edge: flat along the top, its inner bottom
    /// corner sweeping round into the panel.
    private func drawPhoneTab(_ ctx: CGContext, _ rect: CGRect, label: String, leftSide: Bool) {
        guard !rect.isEmpty else { return }
        let sweep = min(rect.height * 0.8, 24)
        let path = leftSide ? Self.roundedPath(rect, tl: 0, tr: 8, br: sweep, bl: 0)
                            : Self.roundedPath(rect, tl: 8, tr: 0, br: 0, bl: sweep)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.35).cgColor)
        style.shoulder.setFill()
        path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.shade(style.shoulder, 1.12), Self.shade(style.shoulder, 0.86)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        ctx.restoreGState()
        drawText(label, in: rect, size: 15, color: UIColor.black.withAlphaComponent(0.5), weight: .heavy,
                 shadow: (UIColor.white.withAlphaComponent(0.5), CGSize(width: 0, height: 1)))
    }

    // MARK: Full-screen landscape

    /// Black around the game, and see-through controls in the skin's colour over it.
    private func drawOverlay(_ ctx: CGContext) {
        ctx.saveGState()
        let outside = UIBezierPath(rect: bounds)
        outside.append(UIBezierPath(rect: layout.screen))
        outside.usesEvenOddFillRule = true
        outside.addClip()
        UIColor.black.setFill()
        UIRectFill(bounds)
        ctx.restoreGState()
        faded(ctx, layout.controlOpacity) { drawOverlayControls() }
    }

    private func drawOverlayControls() {
        // Dark enough to read over a white screen, light outline to read over a black one.
        let fill = Self.shade(style.bodyBottom, 0.55).withAlphaComponent(0.5)
        let line = UIColor.white.withAlphaComponent(0.55)
        let glyph = UIColor.white.withAlphaComponent(0.9)
        func shape(_ path: UIBezierPath) {
            fill.setFill(); path.fill()
            line.setStroke(); path.lineWidth = 1.5; path.stroke()
        }

        // D-pad: a plus with a chevron in each arm.
        let pad = layout.dpad
        let arm = pad.width / 3
        let upright = UIBezierPath(roundedRect: CGRect(x: pad.minX + arm, y: pad.minY, width: arm, height: pad.height), cornerRadius: 8)
        let across = UIBezierPath(roundedRect: CGRect(x: pad.minX, y: pad.minY + arm, width: pad.width, height: arm), cornerRadius: 8)
        let outline = UIBezierPath(cgPath: upright.cgPath.union(across.cgPath))
        shape(outline)
        let c = CGPoint(x: pad.midX, y: pad.midY), reach = pad.width * 0.36, chevron = arm * 0.2
        for (dx, dy) in [(0.0, -1.0), (0.0, 1.0), (-1.0, 0.0), (1.0, 0.0)] {
            let tip = CGPoint(x: c.x + dx * reach, y: c.y + dy * reach)
            let back = CGPoint(x: tip.x - dx * chevron, y: tip.y - dy * chevron)
            let path = UIBezierPath()
            path.move(to: CGPoint(x: back.x + dy * chevron, y: back.y + dx * chevron))
            path.addLine(to: tip)
            path.addLine(to: CGPoint(x: back.x - dy * chevron, y: back.y - dx * chevron))
            path.lineWidth = 2.5; path.lineCapStyle = .round; path.lineJoinStyle = .round
            glyph.setStroke(); path.stroke()
        }

        if !layout.circlePad.isEmpty {
            let pad = layout.circlePad
            shape(UIBezierPath(ovalIn: pad))
            let nub = pad.insetBy(dx: pad.width * 0.24, dy: pad.height * 0.24)
            line.setStroke()
            let nubPath = UIBezierPath(ovalIn: nub); nubPath.lineWidth = 1.5; nubPath.stroke()
        }

        func round(_ rect: CGRect, _ text: String, size: CGFloat) {
            guard !rect.isEmpty else { return }
            shape(UIBezierPath(ovalIn: rect))
            drawText(text, in: rect, size: size, color: glyph, weight: .bold)
        }
        round(layout.a, "A", size: layout.a.height * 0.4)
        round(layout.b, "B", size: layout.b.height * 0.4)
        round(layout.ab, "AB", size: layout.ab.height * 0.32)
        if layout.hasFaceDiamond {
            round(layout.x, "X", size: layout.x.height * 0.4)
            round(layout.y, "Y", size: layout.y.height * 0.4)
        }

        func pill(_ rect: CGRect, _ text: String, size: CGFloat) {
            guard !rect.isEmpty else { return }
            shape(UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2))
            drawText(text, in: rect, size: size, color: glyph, weight: .bold, kern: 1)
        }
        if layout.hasShoulders {
            pill(layout.l, "L", size: 16)
            pill(layout.r, "R", size: 16)
        }
        pill(layout.select, "SELECT", size: 9)
        pill(layout.start, "START", size: 9)
        pill(layout.menu, "MENU", size: 9)
        pill(layout.home, "HOME", size: 9)
    }

    /// Draws a control, half see-through where it lies over the game screen, and
    /// at the opacity set in Edit Layout.
    private func overScreen(_ ctx: CGContext, _ rect: CGRect, _ body: () -> Void) {
        let overlaps = rect.insetBy(dx: -4, dy: -4).intersects(layout.screen)
        faded(ctx, (overlaps ? 0.7 : 1) * layout.controlOpacity, body)
    }

    func faded(_ ctx: CGContext, _ alpha: Double, _ body: () -> Void) {
        guard alpha < 1 else { return body() }
        ctx.saveGState()
        ctx.setAlpha(alpha)
        ctx.beginTransparencyLayer(auxiliaryInfo: nil)
        body()
        ctx.endTransparencyLayer()
        ctx.restoreGState()
    }

    private func drawBody(_ ctx: CGContext) {
        let shape: UIBezierPath
        if layout.landscape {
            shape = UIBezierPath(rect: bounds)
        } else {
            switch style.kind {
            // The original's rounded corners would leave gaps in the display's
            // corners: fill them square and let the display's own curve shape them.
            case .classic: shape = UIBezierPath(rect: bounds)
            case .color: shape = Self.roundedPath(bounds, tl: 0, tr: 0, br: 40, bl: 40)
            case .advance, .pad, .clamshell: shape = Self.roundedPath(bounds, tl: 0, tr: 0, br: 30, bl: 30)
            }
        }
        // Outside the body shape is black; the screen area is left clear.
        ctx.saveGState()
        let outside = UIBezierPath(rect: bounds)
        outside.append(screenPath)
        outside.usesEvenOddFillRule = true
        outside.addClip()
        UIColor.black.setFill()
        UIRectFill(bounds)
        shape.addClip()
        let colors = [style.bodyTop.cgColor, style.bodyBottom.cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.drawLinearGradient(gradient, start: .zero, end: CGPoint(x: 0, y: bounds.height), options: [])
        }
        if hasShellDetail { drawShell(ctx) }
        if style.kind == .pad { drawPadShape(ctx) }
        ctx.restoreGState()
    }

    /// The pad's outline moulded into the body: a round lobe under each hand,
    /// joined by a bridge where Select and Start sit, raised a little from the
    /// plastic around it. Drawn behind the screen's frame.
    private func drawPadShape(_ ctx: CGContext) {
        let radius = layout.padLobeRadius
        guard !layout.dpad.isEmpty, layout.hasFaceDiamond, radius > 0 else { return }
        let (left, right) = layout.padLobeCentres
        let lobes = CGMutablePath()
        lobes.addEllipse(in: CGRect(x: left.x - radius, y: left.y - radius, width: 2 * radius, height: 2 * radius))
        lobes.addEllipse(in: CGRect(x: right.x - radius, y: right.y - radius, width: 2 * radius, height: 2 * radius))
        let bridgeHeight = radius * 1.25
        let bridge = CGPath(rect: CGRect(x: left.x, y: (left.y + right.y) / 2 - bridgeHeight / 2,
                                         width: right.x - left.x, height: bridgeHeight), transform: nil)
        let outline = UIBezierPath(cgPath: lobes.union(bridge, using: .winding))

        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 8, color: UIColor.black.withAlphaComponent(0.25).cgColor)
        Self.shade(style.bodyTop, 1.04).setFill()
        outline.fill()
        ctx.restoreGState()

        ctx.saveGState()
        outline.addClip()
        Self.linear(ctx, colors: [Self.shade(style.bodyTop, 1.06), style.bodyBottom],
                    from: CGPoint(x: 0, y: left.y - radius), to: CGPoint(x: 0, y: left.y + radius))
        ctx.restoreGState()
        // A light edge along the top of the moulding and a seam round it.
        outline.lineWidth = 1.5
        UIColor.black.withAlphaComponent(0.12).setStroke()
        outline.stroke()
        let lip = outline.copy() as! UIBezierPath
        lip.apply(CGAffineTransform(translationX: 0, y: 1.2))
        lip.lineWidth = 1
        UIColor.white.withAlphaComponent(0.25).setStroke()
        lip.stroke()
    }

    /// Colour and Advance bodies get moulded-plastic detail; the original keeps its flat look.
    private var hasShellDetail: Bool { style.kind != .classic }

    /// Moulded-shell detail, drawn clipped to the body: a soft sheen across the
    /// plastic. (No lines along the outline: the display's edges would cut them off.)
    private func drawShell(_ ctx: CGContext) {
        // Sheen: slightly lighter towards the top left, falling off across the body.
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.07), UIColor.white.withAlphaComponent(0)],
                    from: .zero, to: CGPoint(x: bounds.width * 0.6, y: bounds.height * 0.55))
        // Lower part curves away from the light.
        Self.linear(ctx, colors: [UIColor.black.withAlphaComponent(0), UIColor.black.withAlphaComponent(0.10)],
                    from: CGPoint(x: 0, y: bounds.height * 0.7), to: CGPoint(x: 0, y: bounds.height))
    }

    /// A recess moulded into the body for a control to sit in: darker inside,
    /// shadowed under its upper edge, with a lit lip along its lower edge.
    private func drawWell(_ ctx: CGContext, _ path: UIBezierPath) {
        let tint = Self.shade(style.bodyBottom, 0.62)
        ctx.saveGState()
        path.addClip()
        tint.withAlphaComponent(0.55).setFill()
        path.fill()
        // Inner shadow: fill everything outside the well with a shadow falling inwards.
        let surround = UIBezierPath(rect: path.bounds.insetBy(dx: -20, dy: -20))
        surround.append(path)
        surround.usesEvenOddFillRule = true
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.55).cgColor)
        UIColor.black.setFill()
        surround.fill()
        ctx.restoreGState()

        // Lit lip below the recess.
        ctx.saveGState()
        let outside = UIBezierPath(rect: path.bounds.insetBy(dx: -4, dy: -4))
        outside.append(path)
        outside.usesEvenOddFillRule = true
        outside.addClip()
        let lip = path.copy() as! UIBezierPath
        lip.apply(CGAffineTransform(translationX: 0, y: 1))
        lip.lineWidth = 1.5
        UIColor.white.withAlphaComponent(0.14).setStroke()
        lip.stroke()
        ctx.restoreGState()
    }

    /// The opening the game shows through, with rounded top corners where the display curves.
    private var screenPath: UIBezierPath {
        let radius = layout.screenTopCornerRadius
        if layout.followsTopRightCorner { return followingTopRight(UIBezierPath(rect: layout.screen), layout.screen) }
        guard radius > 0 else { return UIBezierPath(rect: layout.screen) }
        return Self.roundedPath(layout.screen, tl: radius, tr: radius, br: 0, bl: 0)
    }

    /// Trims a shape's top-right to a curve concentric with the display's rounded corner.
    private func followingTopRight(_ path: UIBezierPath, _ rect: CGRect) -> UIBezierPath {
        let size = layout.displaySize
        let inset = max(size.width - rect.maxX, 0)
        let radius = max(layout.displayCorner - inset, 0)
        // Only the top and right edges matter; the rest reaches well past the shape.
        let limit = CGRect(x: -size.width, y: inset, width: 2 * size.width - inset, height: 2 * size.height)
        let curve = Self.roundedPath(limit, tl: 0, tr: radius, br: 0, bl: 0)
        return UIBezierPath(cgPath: path.cgPath.intersection(curve.cgPath))
    }

    private func drawBezel(_ ctx: CGContext) {
        let rect = layout.bezel
        guard !rect.isEmpty else { return }
        var path: UIBezierPath
        if layout.mode == .widePortrait {
            path = UIBezierPath(rect: rect)
        } else if style.kind == .classic && !layout.landscape {
            path = Self.roundedPath(rect, tl: 10, tr: 10, br: 10, bl: 10)
        } else {
            path = UIBezierPath(roundedRect: rect, cornerRadius: layout.landscape ? 12 : 14)
        }
        if layout.followsTopRightCorner { path = followingTopRight(path, rect) }
        ctx.saveGState()
        let hole = UIBezierPath(rect: bounds)
        hole.append(screenPath)
        hole.usesEvenOddFillRule = true
        hole.addClip()
        if hasShellDetail && !layout.blackBezel {
            drawSurround(ctx, path, rect)
        } else {
            (layout.blackBezel ? UIColor.black : style.bezel).setFill()
            path.fill()
        }
        ctx.restoreGState()
        guard !layout.blackBezel else { return }

        // Power light in the strip above the screen (the handhelds only).
        guard style.kind != .pad else { return }
        let ledRect = CGRect(x: rect.minX + 12, y: rect.minY + 6, width: 7, height: 7)
        if hasShellDetail {
            drawLED(ledRect)
        } else {
            let led = powerColor(style.led)
            led.withAlphaComponent(0.25).setFill()
            UIBezierPath(ovalIn: ledRect.insetBy(dx: -3, dy: -3)).fill()
            led.setFill()
            UIBezierPath(ovalIn: ledRect).fill()
        }

        if style.kind == .classic {
            // Two thin coloured lines across the top of the bezel.
            let x0 = rect.minX + 28, x1 = rect.maxX - 12
            style.stripeTop.setFill()
            UIBezierPath(rect: CGRect(x: x0, y: rect.minY + 6, width: x1 - x0, height: 2)).fill()
            style.stripeBottom.setFill()
            UIBezierPath(rect: CGRect(x: x0, y: rect.minY + 10, width: x1 - x0, height: 2)).fill()
        }
    }

    /// The dark glass around the screen on Colour and Advance shells: sunk into the
    /// body, a touch lighter at the top, bevelled inwards to the screen.
    private func drawSurround(_ ctx: CGContext, _ path: UIBezierPath, _ rect: CGRect) {
        // Sunk into the body: lit lip below, shadow above.
        let lip = path.copy() as! UIBezierPath
        lip.apply(CGAffineTransform(translationX: 0, y: 1.5))
        UIColor.white.withAlphaComponent(0.13).setFill()
        lip.fill()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 3, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        UIColor.black.setFill()
        path.fill()
        ctx.restoreGState()

        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.shade(style.bezel, 0.9), Self.shade(style.bezel, 0.45)],
                    from: CGPoint(x: rect.midX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.maxY))
        // Bevel: a faint light edge round the outside, falling to shadow at the screen.
        let edge = path.copy() as! UIBezierPath
        edge.lineWidth = 2
        UIColor.white.withAlphaComponent(0.08).setStroke()
        edge.stroke()
        ctx.restoreGState()

        // Inner bevel: the glass steps down to the screen.
        let screenEdge = screenPath
        screenEdge.lineWidth = 5
        UIColor.black.withAlphaComponent(0.6).setStroke()
        screenEdge.stroke()
    }

    /// A small recessed lens with the light glowing in it (no highlight dot).
    func drawLED(_ rect: CGRect, color: UIColor? = nil, lit: Bool = true) {
        let led = color ?? powerColor(style.led)
        UIColor.black.withAlphaComponent(0.55).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -1.5, dy: -1.5)).fill()
        guard lit else {
            // Off: a dark lens with a hint of its colour.
            Self.shade(led, 0.35).setFill()
            UIBezierPath(ovalIn: rect).fill()
            return
        }
        led.withAlphaComponent(0.22).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -4, dy: -4)).fill()
        Self.shade(led, 0.7).setFill()
        UIBezierPath(ovalIn: rect).fill()
        led.setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: 1.2, dy: 1.2)).fill()
    }

    /// The power light's colour for the battery: its own colour, or, with the battery low and
    /// unplugged, red (a light that's already red goes dim instead), as on the real handhelds.
    func powerColor(_ base: UIColor) -> UIColor {
        guard BatteryStatus.current.isLow else { return base }
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        base.getRed(&r, green: &g, blue: &b, alpha: &a)
        return r > max(g, b) * 1.6 ? Self.shade(base, 0.5) : UIColor(red: 0.95, green: 0.15, blue: 0.12, alpha: 1)
    }

    /// Power light and stripes on the body (landscape, where the bezel is plain black).
    private func drawBodyDetails() {
        if !layout.stripes.isEmpty && style.kind == .classic {
            let rect = layout.stripes
            style.stripeTop.setFill()
            UIBezierPath(rect: CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 2)).fill()
            style.stripeBottom.setFill()
            UIBezierPath(rect: CGRect(x: rect.minX, y: rect.minY + 4, width: rect.width, height: 2)).fill()
        }
        if !layout.led.isEmpty && hasShellDetail {
            drawLED(layout.led)
        } else if !layout.led.isEmpty {
            // A small recessed lens with the light in it.
            UIColor.black.withAlphaComponent(0.25).setFill()
            UIBezierPath(ovalIn: layout.led.insetBy(dx: -2, dy: -2)).fill()
            let led = powerColor(style.led)
            led.withAlphaComponent(0.25).setFill()
            UIBezierPath(ovalIn: layout.led.insetBy(dx: -3, dy: -3)).fill()
            led.setFill()
            UIBezierPath(ovalIn: layout.led).fill()
        }
    }

    private func drawWordmark() {
        let rect = layout.wordmark
        guard !rect.isEmpty else { return }
        switch style.kind {
        case .classic:
            let base = UIFont.systemFont(ofSize: 19, weight: .heavy)
            let italic = base.fontDescriptor.withSymbolicTraits([.traitItalic, .traitBold]).map { UIFont(descriptor: $0, size: 19) } ?? base
            drawText("PocketPlay", in: rect.insetBy(dx: layout.landscape ? 0 : 6, dy: 0), font: italic, color: style.label,
                     align: layout.landscape ? .center : .left)
        case .color:
            drawText("POCKETPLAY", in: rect, size: 14, color: style.label, weight: .heavy, kern: 2)
        case .advance:
            drawText("POCKETPLAY", in: rect, size: 12, color: style.label, weight: .bold, kern: 3)
        case .pad:
            drawText("POCKETPLAY", in: rect, size: 13, color: style.label, weight: .heavy, kern: 2.5)
        case .clamshell:
            drawText("POCKETPLAY", in: rect, size: 12, color: style.label, weight: .semibold, kern: 3.5)
        }
    }

    private func drawSpeaker(_ ctx: CGContext) {
        let rect = layout.speaker
        guard !rect.isEmpty else { return }
        switch style.kind {
        case .classic:
            ctx.saveGState()
            ctx.translateBy(x: rect.midX, y: rect.midY)
            ctx.rotate(by: -0.5)
            for i in 0..<6 {
                let slot = CGRect(x: CGFloat(i) * 12 - 33, y: -24, width: 6, height: 48)
                UIColor.white.withAlphaComponent(0.35).setFill()
                UIBezierPath(roundedRect: slot.offsetBy(dx: 0.8, dy: 0.8), cornerRadius: 3).fill()
                style.speaker.setFill()
                UIBezierPath(roundedRect: slot, cornerRadius: 3).fill()
            }
            ctx.restoreGState()
        case .pad, .clamshell:
            break
        case .color, .advance:
            let rows = 4, cols = 5, dot: CGFloat = 6
            let gapX = (rect.width - CGFloat(cols) * dot) / CGFloat(cols - 1)
            let gapY = (rect.height - CGFloat(rows) * dot) / CGFloat(rows - 1)
            for row in 0..<rows {
                for col in 0..<cols where (row + col) % 2 == 0 {
                    let hole = CGRect(x: rect.minX + CGFloat(col) * (dot + gapX),
                                      y: rect.minY + CGFloat(row) * (dot + gapY), width: dot, height: dot)
                    UIColor.white.withAlphaComponent(0.12).setFill()
                    UIBezierPath(ovalIn: hole.offsetBy(dx: 0.6, dy: 0.8)).fill()
                    style.speaker.setFill()
                    UIBezierPath(ovalIn: hole).fill()
                }
            }
        }
    }

    // MARK: 3D controls

    /// A domed round key: drop shadow, dark rim and shading from base colour to darker edge.
    private func drawDomeKey(_ ctx: CGContext, _ rect: CGRect, letter: String, color: UIColor, isPressed: Bool) {
        let face = isPressed ? rect.offsetBy(dx: 0, dy: 2) : rect
        let base = isPressed ? Self.shade(color, 0.82) : color

        // Socket in the body around the key (Colour and Advance shells draw a full well instead).
        if !hasShellDetail {
            UIColor.black.withAlphaComponent(0.18).setFill()
            UIBezierPath(ovalIn: rect.insetBy(dx: -4, dy: -4).offsetBy(dx: 0, dy: 1)).fill()
        }

        // Drop shadow and rim.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: isPressed ? 1 : 4), blur: isPressed ? 2 : 7,
                      color: UIColor.black.withAlphaComponent(0.5).cgColor)
        Self.shade(base, 0.6).setFill()
        UIBezierPath(ovalIn: face).fill()
        ctx.restoreGState()

        // Dome: lighter top-left to darker bottom-right.
        let dome = face.insetBy(dx: 1.5, dy: 1.5)
        ctx.saveGState()
        UIBezierPath(ovalIn: dome).addClip()
        let light = Self.shade(base, 1.1)
        let dark = Self.shade(base, 0.72)
        Self.radial(ctx, colors: [light, base, dark],
                    from: CGPoint(x: dome.minX + dome.width * 0.35, y: dome.minY + dome.height * 0.3), r0: 0,
                    to: CGPoint(x: dome.midX, y: dome.midY), r1: dome.width * 0.62)
        ctx.restoreGState()

        // Embossed letter on the key.
        let lightText = Self.luminance(color) < 0.5
        let text = style.faceKeys == nil ? style.keyText
            : (lightText ? UIColor(white: 1, alpha: 0.88) : UIColor(white: 0.12, alpha: 0.85))
        drawText(letter, in: face, size: rect.width * 0.36, color: text, weight: .heavy,
                 shadow: (lightText ? UIColor.black.withAlphaComponent(0.55) : UIColor.white.withAlphaComponent(0.6),
                          CGSize(width: 0, height: lightText ? 1 : -1)))
    }

    /// The original model's angled, slightly darker strip that A and B sit in.
    private func drawButtonWell(_ ctx: CGContext) {
        let a = layout.a, b = layout.b
        guard !a.isEmpty, !b.isEmpty else { return }
        let dx = a.midX - b.midX, dy = a.midY - b.midY
        let length = hypot(dx, dy) + a.width + 14
        let height = a.width + 14
        ctx.saveGState()
        ctx.translateBy(x: (a.midX + b.midX) / 2, y: (a.midY + b.midY) / 2)
        ctx.rotate(by: atan2(dy, dx))
        UIColor.black.withAlphaComponent(0.09).setFill()
        UIBezierPath(roundedRect: CGRect(x: -length / 2, y: -height / 2, width: length, height: height),
                     cornerRadius: height / 2).fill()
        ctx.restoreGState()
    }

    /// The cross: bevelled edges, shaded faces, a dimple in the middle.
    /// A round recess with a domed, finely ridged cap in it, drawn at rest.
    func drawCirclePad(_ ctx: CGContext, _ rect: CGRect, part: CirclePadPart = .both) {
        guard !rect.isEmpty else { return }
        if hasShellDetail && part != .cap { drawWell(ctx, UIBezierPath(ovalIn: rect)) }
        guard part != .well else { return }
        let cap = rect.insetBy(dx: rect.width * 0.12, dy: rect.height * 0.12)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 4, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        style.dpad.setFill()
        UIBezierPath(ovalIn: cap).fill()
        ctx.restoreGState()
        let colors = [UIColor.white.withAlphaComponent(0.16).cgColor, UIColor.black.withAlphaComponent(0.18).cgColor] as CFArray
        if let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors, locations: [0, 1]) {
            ctx.saveGState()
            UIBezierPath(ovalIn: cap).addClip()
            ctx.drawLinearGradient(gradient, start: CGPoint(x: cap.midX, y: cap.minY), end: CGPoint(x: cap.midX, y: cap.maxY), options: [])
            ctx.restoreGState()
        }
        UIColor.white.withAlphaComponent(0.10).setStroke()
        for ring in [0.30, 0.55, 0.80] {
            let inset = cap.width * (1 - ring) / 2
            let path = UIBezierPath(ovalIn: cap.insetBy(dx: inset, dy: inset))
            path.lineWidth = 1
            path.stroke()
        }
    }

    private func drawDPad(_ ctx: CGContext) {
        let rect = layout.dpad
        guard !rect.isEmpty else { return }
        let arm = rect.width / 3
        let cross = Self.crossPath(rect, radius: 6)

        // Drop shadow.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 7, color: UIColor.black.withAlphaComponent(0.5).cgColor)
        style.dpad.setFill()
        cross.fill()
        ctx.restoreGState()

        ctx.saveGState()
        cross.addClip()
        Self.linear(ctx, colors: [Self.shade(style.dpad, 1.1), style.dpad, Self.shade(style.dpad, 0.75)],
                    from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.maxX, y: rect.maxY))

        let arms: [(GameButton, CGRect, CGFloat)] = [
            (.up, CGRect(x: rect.minX + arm, y: rect.minY, width: arm, height: arm), -.pi / 2),
            (.down, CGRect(x: rect.minX + arm, y: rect.maxY - arm, width: arm, height: arm), .pi / 2),
            (.left, CGRect(x: rect.minX, y: rect.minY + arm, width: arm, height: arm), .pi),
            (.right, CGRect(x: rect.maxX - arm, y: rect.minY + arm, width: arm, height: arm), 0),
        ]

        // Bevel: shade along the bottom/right edges.
        let shade = cross.copy() as! UIBezierPath
        shade.apply(CGAffineTransform(translationX: -1.5, y: -1.5))
        shade.lineWidth = 3
        UIColor.black.withAlphaComponent(0.35).setStroke()
        shade.stroke()

        // Concave dimple in the centre.
        let dimple = CGRect(x: rect.midX - arm * 0.32, y: rect.midY - arm * 0.32, width: arm * 0.64, height: arm * 0.64)
        UIBezierPath(ovalIn: dimple).addClip()
        Self.linear(ctx, colors: [Self.shade(style.dpad, 0.6), style.dpad],
                    from: CGPoint(x: dimple.minX, y: dimple.minY), to: CGPoint(x: dimple.maxX, y: dimple.maxY))
        ctx.restoreGState()

        // Raised arrows, a little darker with a light edge underneath.
        for (_, armRect, angle) in arms {
            let c = CGPoint(x: armRect.midX + cos(angle) * arm * 0.08, y: armRect.midY + sin(angle) * arm * 0.08)
            let r = arm * 0.15
            let triangle = UIBezierPath()
            for i in 0..<3 {
                let a = angle + CGFloat(i) * 2 * .pi / 3
                let p = CGPoint(x: c.x + cos(a) * r, y: c.y + sin(a) * r)
                if i == 0 { triangle.move(to: p) } else { triangle.addLine(to: p) }
            }
            triangle.close()
            UIColor.black.withAlphaComponent(0.4).setFill()
            triangle.fill()
        }
    }

    /// Slanted on the classic and pad bodies in portrait, level otherwise.
    private var startSelectAngle: CGFloat {
        (style.kind == .classic || style.kind == .pad) && !layout.landscape ? -0.45 : 0
    }

    private func drawStartSelect(_ ctx: CGContext, _ rect: CGRect, label: String, isPressed: Bool) {
        guard !rect.isEmpty else { return }
        let labelSize: CGFloat = 10
        if layout.roundStartSelect {
            drawRaised(ctx, UIBezierPath(ovalIn: isPressed ? rect.offsetBy(dx: 0, dy: 1) : rect),
                       bounds: rect, color: style.pill, isPressed: isPressed)
            drawText(label, in: CGRect(x: rect.midX - 40, y: rect.maxY + 3, width: 80, height: 14),
                     size: labelSize, color: style.label, weight: .bold, kern: 1)
            return
        }
        let angle = startSelectAngle
        ctx.saveGState()
        ctx.translateBy(x: rect.midX, y: rect.midY)
        ctx.rotate(by: angle)
        let local = CGRect(x: -rect.width / 2, y: -rect.height / 2, width: rect.width, height: rect.height)
        let face = isPressed ? local.offsetBy(dx: 0, dy: 1) : local
        drawRaised(ctx, UIBezierPath(roundedRect: face, cornerRadius: face.height / 2),
                   bounds: face, color: style.pill, isPressed: isPressed)
        drawText(label, in: CGRect(x: -45, y: local.maxY + 3, width: 90, height: 14),
                 size: labelSize, color: style.label, weight: .bold, kern: 1)
        ctx.restoreGState()
    }

    private func drawShoulder(_ ctx: CGContext, _ rect: CGRect, label: String, isPressed: Bool) {
        guard !rect.isEmpty else { return }
        let face = isPressed ? rect.offsetBy(dx: 0, dy: 2) : rect
        let path = UIBezierPath(roundedRect: face, cornerRadius: 12)
        drawRaised(ctx, path, bounds: face, color: style.shoulder, isPressed: isPressed)
        if style.kind == .advance {
            // Grip ridges towards the outer end, as moulded into the shoulder buttons.
            ctx.saveGState()
            path.addClip()
            let outerLeft = label == "L"
            let spacing: CGFloat = 4, count = 4
            for i in 0..<count {
                let offset = 12 + CGFloat(i) * spacing
                let x = outerLeft ? face.minX + offset : face.maxX - offset
                let groove = CGRect(x: x - 0.75, y: face.minY + face.height * 0.22, width: 1.5, height: face.height * 0.56)
                UIColor.black.withAlphaComponent(0.20).setFill()
                UIBezierPath(roundedRect: groove, cornerRadius: 0.75).fill()
                UIColor.white.withAlphaComponent(0.35).setFill()
                UIBezierPath(rect: groove.offsetBy(dx: 1.5, dy: 0).insetBy(dx: 0.25, dy: 0)).fill()
            }
            ctx.restoreGState()
        }
        drawText(label, in: face, size: 15, color: UIColor.black.withAlphaComponent(0.5), weight: .heavy,
                 shadow: (UIColor.white.withAlphaComponent(0.5), CGSize(width: 0, height: 1)))
    }

    private func drawHomeKey(_ ctx: CGContext) {
        let rect = layout.home
        guard !rect.isEmpty else { return }
        drawRaised(ctx, UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2), bounds: rect,
                   color: Self.shade(style.bodyBottom, 0.8), isPressed: false, subtle: true)
        let symbol = UIImage(systemName: "house.fill", withConfiguration: UIImage.SymbolConfiguration(pointSize: 11, weight: .bold))?
            .withTintColor(style.label.withAlphaComponent(0.85), renderingMode: .alwaysOriginal)
        if let symbol {
            symbol.draw(at: CGPoint(x: rect.midX - symbol.size.width / 2, y: rect.midY - symbol.size.height / 2))
        }
        if !layout.homeLabel.isEmpty {
            drawText("HOME", in: layout.homeLabel, size: 10, color: style.label, weight: .bold, kern: 1)
        }
    }

    private func drawMenuKey(_ ctx: CGContext) {
        let rect = layout.menu
        drawRaised(ctx, UIBezierPath(roundedRect: rect, cornerRadius: rect.height / 2), bounds: rect,
                   color: Self.shade(style.bodyBottom, 0.8), isPressed: false, subtle: true)
        drawText("≡", in: rect, size: 15, color: style.label.withAlphaComponent(0.85), weight: .bold)
        if !layout.menuLabel.isEmpty {
            drawText("MENU", in: layout.menuLabel, size: 10, color: style.label, weight: .bold, kern: 1)
        }
    }

    /// Shared look for pills and shoulders: soft shadow and top-to-bottom shading.
    private func drawRaised(_ ctx: CGContext, _ path: UIBezierPath, bounds rect: CGRect, color: UIColor,
                            isPressed: Bool, subtle: Bool = false) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: isPressed ? 1 : (subtle ? 2 : 3)), blur: isPressed ? 1.5 : 4,
                      color: UIColor.black.withAlphaComponent(subtle ? 0.3 : 0.45).cgColor)
        Self.shade(color, 0.7).setFill()
        path.fill()
        ctx.restoreGState()

        ctx.saveGState()
        path.addClip()
        let top = Self.shade(color, 1.1)
        let bottom = Self.shade(color, 0.78)
        Self.linear(ctx, colors: [top, bottom], from: CGPoint(x: rect.midX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.restoreGState()
    }

    // MARK: Helpers

    /// A plus-shaped outline in one piece (so bevel strokes don't show seams), corners rounded.
    static func crossPath(_ rect: CGRect, radius: CGFloat) -> UIBezierPath {
        let a = rect.width / 3
        let x0 = rect.minX, x1 = x0 + a, x2 = x0 + 2 * a, x3 = rect.maxX
        let y0 = rect.minY, y1 = y0 + a, y2 = y0 + 2 * a, y3 = rect.maxY
        let points = [CGPoint(x: x1, y: y0), CGPoint(x: x2, y: y0), CGPoint(x: x2, y: y1), CGPoint(x: x3, y: y1),
                      CGPoint(x: x3, y: y2), CGPoint(x: x2, y: y2), CGPoint(x: x2, y: y3), CGPoint(x: x1, y: y3),
                      CGPoint(x: x1, y: y2), CGPoint(x: x0, y: y2), CGPoint(x: x0, y: y1), CGPoint(x: x1, y: y1)]
        let path = CGMutablePath()
        let start = CGPoint(x: (points[0].x + points[1].x) / 2, y: points[0].y)
        path.move(to: start)
        for i in 1...points.count {
            let corner = points[i % points.count]
            let next = points[(i + 1) % points.count]
            // Inner corners get a smaller radius so the arms meet cleanly.
            let isInner = [2, 5, 8, 11].contains(i % points.count)
            path.addArc(tangent1End: corner, tangent2End: next, radius: isInner ? radius * 0.5 : radius)
        }
        path.closeSubpath()
        return UIBezierPath(cgPath: path)
    }

    static func shade(_ color: UIColor, _ factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        if factor <= 1 {
            return UIColor(red: r * factor, green: g * factor, blue: b * factor, alpha: a)
        }
        // Lighten towards white.
        let t = min(factor - 1, 1)
        return UIColor(red: r + (1 - r) * t, green: g + (1 - g) * t, blue: b + (1 - b) * t, alpha: a)
    }

    static func luminance(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    static func linear(_ ctx: CGContext, colors: [UIColor], from: CGPoint, to: CGPoint) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return }
        ctx.drawLinearGradient(gradient, start: from, end: to, options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
    }

    static func radial(_ ctx: CGContext, colors: [UIColor], from: CGPoint, r0: CGFloat, to: CGPoint, r1: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(),
                                        colors: colors.map(\.cgColor) as CFArray, locations: nil) else { return }
        ctx.drawRadialGradient(gradient, startCenter: from, startRadius: r0, endCenter: to, endRadius: r1,
                               options: [.drawsAfterEndLocation])
    }

    static func roundedPath(_ rect: CGRect, tl: CGFloat, tr: CGFloat, br: CGFloat, bl: CGFloat) -> UIBezierPath {
        let path = UIBezierPath()
        path.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        path.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        path.addArc(withCenter: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr,
                    startAngle: -.pi / 2, endAngle: 0, clockwise: true)
        path.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        path.addArc(withCenter: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br,
                    startAngle: 0, endAngle: .pi / 2, clockwise: true)
        path.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        path.addArc(withCenter: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl,
                    startAngle: .pi / 2, endAngle: .pi, clockwise: true)
        path.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        path.addArc(withCenter: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl,
                    startAngle: .pi, endAngle: 3 * .pi / 2, clockwise: true)
        path.close()
        return path
    }

    func drawText(_ text: String, in rect: CGRect, size: CGFloat, color: UIColor,
                          align: NSTextAlignment = .center, weight: UIFont.Weight = .semibold, kern: CGFloat = 0,
                          shadow: (UIColor, CGSize)? = nil) {
        drawText(text, in: rect, font: UIFont.systemFont(ofSize: size, weight: weight), color: color,
                 align: align, kern: kern, shadow: shadow)
    }

    func drawText(_ text: String, in rect: CGRect, font: UIFont, color: UIColor,
                          align: NSTextAlignment = .center, kern: CGFloat = 0, shadow: (UIColor, CGSize)? = nil) {
        let style = NSMutableParagraphStyle()
        style.alignment = align
        var attributes: [NSAttributedString.Key: Any] = [.font: font, .foregroundColor: color,
                                                         .paragraphStyle: style, .kern: kern]
        if let (shadowColor, offset) = shadow {
            let s = NSShadow()
            s.shadowColor = shadowColor
            s.shadowOffset = offset
            s.shadowBlurRadius = 0
            attributes[.shadow] = s
        }
        let textHeight = font.lineHeight
        let textRect = CGRect(x: rect.minX, y: rect.midY - textHeight / 2, width: rect.width, height: textHeight)
        (text as NSString).draw(in: textRect, withAttributes: attributes)
    }
}

/// The "Haptic Feedback" setting. Read on every press, so changes apply immediately.
/// Landscape as the whole display for the game, with see-through controls over it.
enum FullScreenSetting {
    static let key = "fullScreenLandscape"
}

/// Settings › Display › "Stretch to Fill" (off unless chosen; a game may choose for itself):
/// with no skin round it (Full-Screen sideways, or controller mode) the picture fills the room
/// clear of the island instead of keeping its shape. Skins and touch screens are never stretched.
enum StretchSetting {
    static let key = "display.stretchToFill"
    static func isOn(_ defaults: UserDefaults = .standard) -> Bool { defaults.bool(forKey: key) }
}

/// Settings › Display › "DS/3DS Screens" in Full-Screen sideways: stacked (as before) or side by side.
enum DSScreensSetting: String, CaseIterable, Identifiable {
    case stacked, sideBySide
    static let key = "display.dsScreens"
    var id: String { rawValue }
    var title: String { self == .stacked ? "Stacked" : "Side by Side" }
    static func current(_ defaults: UserDefaults = .standard) -> DSScreensSetting {
        defaults.string(forKey: key).flatMap(DSScreensSetting.init(rawValue:)) ?? .stacked
    }
}

enum HapticsSetting {
    static let key = "hapticsEnabled"
    static var isEnabled: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }
}
