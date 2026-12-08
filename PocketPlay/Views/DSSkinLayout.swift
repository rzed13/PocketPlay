// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Where everything goes on the DS skins. Where there's room (an open foldable, a
/// tablet) it's a full clamshell: a lid with the top screen and speakers, a hinge,
/// and the touch screen between the controls. On phones and the folded foldable
/// it's a compact pad: both screens in one inset panel at the top, the controls
/// below. Either way the two screens sit apart, each in its own frame.
extension SkinLayout {
    mutating func layoutDS(size: CGSize, insets: UIEdgeInsets) {
        let roomy = min(size.width, size.height) >= 560
        displaySize = size
        displayCorner = Self.displayCornerRadius(size: size, insets: insets)
        if size.width > size.height {
            mode = .landscape
            if roomy {
                layoutClamshellLandscape(size: size, insets: insets)
            } else {
                layoutCompactDSLandscape(size: size, insets: insets)
            }
        } else {
            mode = roomy ? .widePortrait : .portrait
            if roomy {
                layoutClamshellPortrait(size: size, insets: insets)
            } else {
                layoutCompactDSPortrait(size: size, insets: insets)
            }
        }
        screen = upperScreen.union(lowerScreen)
        // Back to the library is in the pause menu; these skins have no Home key.
        home = .zero
        homeLabel = .zero
        menuLabel = .zero
    }

    /// Room under a small round key for its printed name.
    static let dsKeyLabel: CGFloat = 14

    // MARK: Clamshell, upright

    private mutating func layoutClamshellPortrait(size: CGSize, insets: UIEdgeInsets) {
        dsLook = .clamshell
        let w = size.width, h = size.height
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        let top = insets.top, bottom = h - max(insets.bottom, 10)
        let frame: CGFloat = 10

        // The lower half: the touch screen in the middle, a column of controls each side.
        let column = min(max(w * 0.25, 140), 240)
        let dpadSide = min(column - 28, 200)
        let lowerWidth = w - 2 * column - 2 * frame
        let lowerHeight = lowerWidth * 3 / 4
        let shoulderHeight: CGFloat = 36, key: CGFloat = 30
        let columnNeed = shoulderHeight + 14 + dpadSide + 14 + key + Self.dsKeyLabel
        let block = max(lowerHeight + 2 * frame, columnNeed)

        // The lid: the top screen between two speaker grilles, as large as fits.
        let hingeHeight: CGFloat = 30, ledHeight: CGFloat = 16
        let sideRoom: CGFloat = 72
        var upperWidth = w - 2 * sideRoom - 2 * frame
        var upperHeight = upperWidth * 3 / 4
        let fixed = (top + 10) + 2 * frame + 12 + hingeHeight + 12 + ledHeight + 10 + block + 8
        var slack = bottom - fixed - upperHeight
        if slack < 0 {
            upperHeight += slack
            upperWidth = upperHeight * 4 / 3
            slack = 0
        }
        // Spare height: most of it round the top screen, as on the real lid.
        upperBezel = CGRect(x: (w - upperWidth) / 2 - frame, y: top + 10 + slack * 0.4,
                            width: upperWidth + 2 * frame, height: upperHeight + 2 * frame)
        upperScreen = upperBezel.insetBy(dx: frame, dy: frame)
        hinge = CGRect(x: 0, y: upperBezel.maxY + 12 + slack * 0.3, width: w, height: hingeHeight)
        lid = CGRect(x: 0, y: 0, width: w, height: hinge.minY)
        base = CGRect(x: 0, y: hinge.maxY, width: w, height: h - hinge.maxY)
        wordmark = CGRect(x: w / 2 - 90, y: hinge.minY + 4, width: 180, height: hingeHeight - 8)

        // Two grilles of 2 x 3 holes beside the top screen, each with a small mark below.
        let grille = CGSize(width: 26, height: 42)
        for centreX in [upperBezel.minX / 2, (w + upperBezel.maxX) / 2] {
            speakers.append(CGRect(x: centreX - grille.width / 2, y: upperBezel.midY - grille.height / 2 - 8,
                                   width: grille.width, height: grille.height))
        }

        ledRow = CGRect(x: column, y: hinge.maxY + 12 + slack * 0.1, width: w - 2 * column, height: ledHeight)
        let blockTop = ledRow.maxY + 10
        lowerBezel = CGRect(x: column, y: blockTop, width: lowerWidth + 2 * frame, height: lowerHeight + 2 * frame)
        lowerScreen = lowerBezel.insetBy(dx: frame, dy: frame)

        // L and R beside the top of the touch screen, the d-pad and the four keys under them.
        let shoulderWidth = column - 24
        l = CGRect(x: 12, y: blockTop, width: shoulderWidth, height: shoulderHeight)
        r = CGRect(x: w - 12 - shoulderWidth, y: blockTop, width: shoulderWidth, height: shoulderHeight)
        dpad = Self.square(center: CGPoint(x: column / 2, y: l.maxY + 14 + dpadSide / 2), side: dpadSide)
        placeDiamond()
        // Menu under the d-pad; Select and Start under the keys.
        let keyY = max(dpad.maxY, x.maxY, b.maxY) + 14 + key / 2
        menu = inside(Self.square(center: CGPoint(x: dpad.midX, y: keyY), side: key))
        select = inside(Self.square(center: CGPoint(x: w - column / 2 - 24, y: keyY), side: key))
        start = inside(Self.square(center: CGPoint(x: w - column / 2 + 24, y: keyY), side: key))
    }

    // MARK: Clamshell, on its side

    private mutating func layoutClamshellLandscape(size: CGSize, insets: UIEdgeInsets) {
        dsLook = .clamshell
        let w = size.width, h = size.height
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        // The open foldable reports an inset down one side with nothing cut out there.
        let sideInset = Self.isOpenFoldable(size: size) ? 0 : max(insets.left, insets.right)
        let left = max(sideInset, 12), right = w - left
        let top = insets.top, bottom = h - max(insets.bottom, 8)
        let frame: CGFloat = 8, divider: CGFloat = 6

        // The wordmark top centre, the power light top right.
        wordmark = CGRect(x: w / 2 - 90, y: top + 6, width: 180, height: 22)
        ledRow = inside(CGRect(x: right - 24 - 76, y: top + 9, width: 76, height: 16))

        // The screens side by side, as large as fits above L/R and the d-pad.
        let dpadSide = min(h * 0.26, 170)
        let shoulderHeight: CGFloat = 34, key: CGFloat = 30
        let panelTop = wordmark.maxY + 8
        let byWidth = ((right - left) - 2 * frame - divider) / 2 * 3 / 4
        let byHeight = bottom - 8 - dpadSide - 10 - shoulderHeight - 10 - panelTop - 2 * frame
        let s = max(min(byWidth, byHeight), 60), sw = s * 4 / 3
        let panelWidth = 2 * sw + divider + 2 * frame
        panel = CGRect(x: (w - panelWidth) / 2, y: panelTop, width: panelWidth, height: s + 2 * frame)
        upperScreen = CGRect(x: panel.minX + frame, y: panel.minY + frame, width: sw, height: s)
        lowerScreen = CGRect(x: upperScreen.maxX + divider, y: upperScreen.minY, width: sw, height: s)

        // L and R under the screens' outer ends, the d-pad and keys below them.
        let rowTop = panel.maxY + 10
        let slack = max(bottom - 8 - dpadSide - 10 - shoulderHeight - rowTop, 0)
        let shoulderWidth: CGFloat = 150
        l = CGRect(x: left + 14, y: rowTop + slack * 0.3, width: shoulderWidth, height: shoulderHeight)
        r = CGRect(x: right - 14 - shoulderWidth, y: l.minY, width: shoulderWidth, height: shoulderHeight)
        dpad = inside(Self.square(center: CGPoint(x: left + 14 + dpadSide / 2, y: l.maxY + 10 + slack * 0.4 + dpadSide / 2),
                                  side: dpadSide))
        placeDiamond()
        // Start above Select, left of the keys; Menu right of the d-pad.
        let keys = [a, b, x, y].reduce(CGRect.null) { $0.union($1) }
        let column = keys.minX - 18 - key / 2
        start = Self.square(center: CGPoint(x: column, y: keys.midY - 28), side: key)
        select = Self.square(center: CGPoint(x: column, y: keys.midY + 22), side: key)
        menu = Self.square(center: CGPoint(x: dpad.maxX + 18 + key / 2, y: dpad.midY - 3), side: key)
    }

    // MARK: Compact, upright

    /// The font Menu, Start and Select are named in on the compact pad.
    static let dsLabelFont = UIFont.systemFont(ofSize: 12, weight: .semibold)
    static let dsLabelKern: CGFloat = 0.6

    /// How wide a key's printed name is.
    static func dsLabelWidth(_ text: String) -> CGFloat {
        let width = (text as NSString).size(withAttributes: [.font: dsLabelFont, .kern: dsLabelKern]).width
        return ceil(width) + 2
    }

    /// A key's name beside it: to its right, or to its left when `before`.
    private static func label(_ text: String, beside key: CGRect, before: Bool = false) -> KeyLabel {
        let width = dsLabelWidth(text), height: CGFloat = 16
        let x = before ? key.minX - 6 - width : key.maxX + 6
        return KeyLabel(text: text, frame: CGRect(x: x, y: key.midY - height / 2, width: width, height: height))
    }

    private mutating func layoutCompactDSPortrait(size: CGSize, insets: UIEdgeInsets) {
        dsLook = .compact
        let w = size.width, h = size.height
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        let camera = Self.coverCamera(size: size, insets: insets)
        let top = insets.top + 6, bottom = h - max(insets.bottom, 8)
        let margin: CGFloat = 8, pad: CGFloat = 8, frame: CGFloat = 3, gap: CGFloat = 8
        let dpadSide = (min(w * 0.36, h * 0.17, 170)).rounded()
        let tabHeight: CGFloat = 28, key: CGFloat = 24
        let below = 12 + dpadSide + 14 + key + 6

        // Both screens in the panel, as wide as the controls below leave room for;
        // L and R sit in the panel under the touch screen's corners.
        func panelRect(_ s: CGFloat) -> CGRect {
            let width = s * 4 / 3 + 2 * frame + 2 * pad
            return CGRect(x: (w - width) / 2, y: top, width: width,
                          height: pad + 2 * (s + 2 * frame) + gap + tabHeight + 4)
        }
        var s = min((bottom - below - top - pad - 4 * frame - gap - tabHeight - 4) / 2,
                    (w - 2 * margin - 2 * pad - 2 * frame) * 3 / 4).rounded(.down)
        // Clear of the folded foldable's camera.
        if let camera {
            while panelRect(s).intersects(camera.insetBy(dx: -4, dy: -4)), s > 80 { s -= 1 }
        }
        let sw = s * 4 / 3
        panel = panelRect(s)
        upperBezel = CGRect(x: panel.minX + pad, y: panel.minY + pad, width: sw + 2 * frame, height: s + 2 * frame)
        upperScreen = upperBezel.insetBy(dx: frame, dy: frame)
        lowerBezel = upperBezel.offsetBy(dx: 0, dy: upperBezel.height + gap)
        lowerScreen = lowerBezel.insetBy(dx: frame, dy: frame)

        let tabWidth = max(lowerBezel.width * 0.34, 74)
        l = CGRect(x: lowerBezel.minX, y: lowerBezel.maxY, width: tabWidth, height: tabHeight)
        r = CGRect(x: lowerBezel.maxX - tabWidth, y: lowerBezel.maxY, width: tabWidth, height: tabHeight)

        // Menu at the left, Start in the middle, Select at the right, each named beside it.
        let rowY = bottom - 6 - key / 2
        let edge = margin + 14
        menu = Self.square(center: CGPoint(x: edge + key / 2, y: rowY), side: key)
        let startGroup = key + 6 + Self.dsLabelWidth("START")
        start = Self.square(center: CGPoint(x: (w - startGroup) / 2 + key / 2, y: rowY), side: key)
        select = Self.square(center: CGPoint(x: w - edge - key / 2, y: rowY), side: key)
        keyLabels = [Self.label("MENU", beside: menu), Self.label("START", beside: start),
                     Self.label("SELECT", beside: select, before: true)]

        let bandTop = panel.maxY + 12, bandBottom = rowY - key / 2 - 14
        dpad = inside(Self.square(center: CGPoint(x: margin + 14 + dpadSide / 2, y: (bandTop + bandBottom) / 2), side: dpadSide))
        placeDiamond(camera: camera)
    }

    // MARK: Compact, on its side

    private mutating func layoutCompactDSLandscape(size: CGSize, insets: UIEdgeInsets) {
        dsLook = .compact
        let w = size.width, h = size.height
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        // The folded foldable's camera is a small hole in one corner (not the whole side
        // iOS reports), so only that spot is kept clear.
        let camera = Self.coverCamera(size: size, insets: insets)
        let sideMargin = camera == nil ? max(insets.left, insets.right, 10) : 10
        let left = sideMargin, right = w - sideMargin
        let top = max(insets.top, 6), bottom = h - max(insets.bottom, 8)
        let pad: CGFloat = 6, frame: CGFloat = 3, gap: CGFloat = 8
        let dpadSide = (min(h * 0.30, 140)).rounded()
        let key: CGFloat = 22, tabHeight: CGFloat = 24

        // The d-pad and keys in the bottom corners.
        dpad = inside(Self.square(center: CGPoint(x: left + 8 + dpadSide / 2, y: bottom - 4 - dpadSide / 2), side: dpadSide))
        placeDiamond(camera: camera)
        // Menu, Start and Select in a row along the bottom, centred, each named to its right.
        let rowY = bottom - 4 - key / 2
        let names = ["MENU", "START", "SELECT"], spacing: CGFloat = 22
        let widths = names.map { key + 6 + Self.dsLabelWidth($0) }
        var cursor = (w - widths.reduce(0, +) - spacing * CGFloat(names.count - 1)) / 2
        var keys: [CGRect] = []
        for width in widths {
            keys.append(Self.square(center: CGPoint(x: cursor + key / 2, y: rowY), side: key))
            cursor += width + spacing
        }
        (menu, start, select) = (keys[0], keys[1], keys[2])
        keyLabels = zip(names, keys).map { Self.label($0, beside: $1) }
        let row = keyLabels.reduce(menu.union(select)) { $0.union($1.frame) }

        // The screens side by side in one panel at the top, as large as fits clear of the rest,
        // with L and R in the panel under the screens' inner corners.
        let face = [a, b, self.x, self.y].reduce(CGRect.null) { $0.union($1) }
        var obstacles = [dpad, face, row].map { $0.insetBy(dx: -8, dy: -8) }
        if let camera { obstacles.append(camera.insetBy(dx: -4, dy: -4)) }
        // Centred, unless the folded foldable's camera is in the way: then moved off it.
        var shift: CGFloat = 0
        func parts(_ s: CGFloat) -> (panel: CGRect, l: CGRect, r: CGRect) {
            let sw = s * 4 / 3
            let width = 2 * (sw + 2 * frame) + gap + 2 * pad
            let panel = CGRect(x: (w - width) / 2 + shift, y: top, width: width,
                               height: pad + s + 2 * frame + tabHeight + 3)
            let tabWidth = max((sw + 2 * frame) * 0.4, 72)
            let tabTop = panel.minY + pad + s + 2 * frame
            return (panel, CGRect(x: panel.midX - gap / 2 - tabWidth, y: tabTop, width: tabWidth, height: tabHeight),
                    CGRect(x: panel.midX + gap / 2, y: tabTop, width: tabWidth, height: tabHeight))
        }
        func fits(_ s: CGFloat) -> Bool {
            let p = parts(s)
            return p.panel.minX >= left && p.panel.maxX <= right
                && !obstacles.contains { $0.intersects(p.panel) }
                && Self.insideCorners(p.panel, size: size, radius: corner) == p.panel
        }
        let widest = ((((right - left) - 2 * pad - gap) / 2 - 2 * frame) * 3 / 4).rounded(.down)
        var s = widest
        while !fits(s), s > 60 { s -= 1 }
        if let camera, camera.midY < h / 2 {
            // Try it beside the camera instead, and keep whichever is bigger.
            let centred = s
            var beside = widest
            func shiftFor(_ s: CGFloat) -> CGFloat {
                let width = 2 * (s * 4 / 3 + 2 * frame) + gap + 2 * pad
                return camera.midX < w / 2 ? max(camera.maxX + 6 - (w - width) / 2, 0)
                                           : min(camera.minX - 6 - (w + width) / 2, 0)
            }
            shift = shiftFor(beside)
            while !fits(beside), beside > 60 { beside -= 1; shift = shiftFor(beside) }
            if beside > centred {
                s = beside
            } else {
                shift = 0
                s = centred
            }
        }
        let placed = parts(s)
        panel = placed.panel
        (l, r) = (placed.l, placed.r)
        let sw = s * 4 / 3
        upperBezel = CGRect(x: panel.minX + pad, y: panel.minY + pad, width: sw + 2 * frame, height: s + 2 * frame)
        lowerBezel = upperBezel.offsetBy(dx: upperBezel.width + gap, dy: 0)
        upperScreen = upperBezel.insetBy(dx: frame, dy: frame)
        lowerScreen = lowerBezel.insetBy(dx: frame, dy: frame)
    }

    /// The pieces of the picture to draw apart, in the screen view's own points:
    /// the top half into the top screen, the touch screen's part into the lower one.
    var screenParts: [ScreenPart] {
        guard !upperScreen.isEmpty, !lowerScreen.isEmpty else { return [] }
        let origin = screen.origin
        return [ScreenPart(source: CGRect(x: 0, y: 0, width: 1, height: 0.5),
                           frame: upperScreen.offsetBy(dx: -origin.x, dy: -origin.y)),
                ScreenPart(source: CGRect(x: touchArea.minX, y: 0.5, width: touchArea.width, height: 0.5),
                           frame: lowerScreen.offsetBy(dx: -origin.x, dy: -origin.y))]
    }
}
