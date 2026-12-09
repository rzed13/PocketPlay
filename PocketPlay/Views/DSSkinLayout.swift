// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Where everything goes on the DS and 3DS skins. Where there's room (an open
/// foldable, a tablet) it's a full clamshell: a lid with the top screen and speakers,
/// a hinge, and the touch screen between the controls. On phones and the folded
/// foldable it's a compact pad: both screens in one panel at the top, the controls
/// below. Either way the two screens sit apart, each in its own frame. The 3DS's
/// top screen is wider (5:3), and its circle pad sits above the d-pad.
extension SkinLayout {
    mutating func layoutDS(size: CGSize, insets: UIEdgeInsets, platform: GamePlatform = .nds) {
        // The foldable (open or closed) and tablets get the clamshell; phones the compact pad.
        let roomy = min(size.width, size.height) / max(size.width, size.height) > 0.6
        let threeDS = platform == .n3ds
        displaySize = size
        displayCorner = Self.displayCornerRadius(size: size, insets: insets)
        if size.width > size.height {
            mode = .landscape
            if roomy {
                layoutClamshellLandscape(size: size, insets: insets, threeDS: threeDS)
            } else {
                layoutCompactDSLandscape(size: size, insets: insets, threeDS: threeDS)
            }
        } else {
            mode = size.width >= 560 ? .widePortrait : .portrait
            if roomy {
                layoutClamshellPortrait(size: size, insets: insets, threeDS: threeDS)
            } else {
                layoutCompactDSPortrait(size: size, insets: insets, threeDS: threeDS)
            }
        }
        menuLabel = .zero
        homeLabel = .zero
        if home.isEmpty { placeDSHome(insets: insets) }
        if dsLook == .compact { placeCompactLights(insets: insets) }
        screen = upperScreen.union(lowerScreen)
    }

    /// Home (back to the library): a key like Menu's, named the same way, as near Menu as
    /// there's room for: beside its name, then above or below it; failing those, the row
    /// Menu shares with Start and Select is spread out to take four keys.
    private mutating func placeDSHome(insets: UIEdgeInsets) {
        home = .zero
        guard !menu.isEmpty, let menuName = keyLabels.first(where: { $0.text == "MENU" }) else { return }
        let key = menu.width, size = menuName.size
        let floor = displaySize.height - max(insets.bottom, 4) - 2
        let blocked = ([upperBezel, lowerBezel, wordmark, ledRow, hinge] + speakers + controlsBesideScreens)
            .filter { !$0.isEmpty }.map { $0.insetBy(dx: -4, dy: -4) }
        func fits(_ k: CGRect, _ name: KeyLabel) -> Bool {
            let both = k.union(name.frame)
            return both.minX >= max(insets.left, 4) && both.maxX <= displaySize.width - max(insets.right, 4)
                && both.minY >= insets.top + 2 && both.maxY <= floor
                && Self.insideCorners(both, size: displaySize, radius: displayCorner, margin: 4) == both
                && !blocked.contains { $0.intersects(both) }
        }
        let step = key + 10
        let candidates = [
            CGPoint(x: menuName.frame.maxX + 14 + key / 2, y: menu.midY),
            CGPoint(x: menu.midX, y: menu.midY - step),
            CGPoint(x: menu.midX, y: menu.midY + step),
        ]
        for c in candidates {
            let k = Self.square(center: c, side: key)
            let name = Self.label("HOME", beside: k, size: size)
            if fits(k, name) {
                home = k
                keyLabels.append(name)
                return
            }
        }
        // Spread the row: Menu, Home, Start, Select (those level with Menu), evenly apart.
        var row: [(text: String, key: CGRect, before: Bool)] = [("MENU", menu, false), ("HOME", menu, false)]
        for (text, k) in [("START", start), ("SELECT", select)] where abs(k.midY - menu.midY) < 1 {
            let before = keyLabels.first { $0.text == text }.map { $0.frame.maxX <= k.minX } ?? false
            row.append((text, k, before))
        }
        let widths = row.map { key + 6 + Self.dsLabelWidth($0.text, size: size) }
        let left = menu.minX
        let right = row.count > 2
            ? max(row.last!.key.maxX, keyLabels.first { $0.text == row.last!.text }?.frame.maxX ?? 0)
            : displaySize.width - max(insets.right, 8) - 8
        let gap = (right - left - widths.reduce(0, +)) / CGFloat(max(row.count - 1, 1))
        if gap >= 8 {
            var cursor = left
            var placed: [String: CGRect] = [:], names: [KeyLabel] = []
            for (item, width) in zip(row, widths) {
                let keyX = item.before ? cursor + width - key : cursor
                let k = CGRect(x: keyX, y: menu.minY, width: key, height: key)
                placed[item.text] = k
                names.append(Self.label(item.text, beside: k, before: item.before, size: size))
                cursor += width + gap
            }
            // Clear of everything but the row itself.
            let rowTexts = Set(row.map(\.text))
            var fixed: [CGRect] = [upperBezel, lowerBezel, wordmark, ledRow, hinge, l, r, dpad, circlePad, a, b, x, y]
            fixed += speakers
            for k in [start, select] where !row.contains(where: { $0.key == k }) { fixed.append(k) }
            for name in keyLabels where !rowTexts.contains(name.text) { fixed.append(name.frame) }
            let others: [CGRect] = fixed.filter { !$0.isEmpty }.map { $0.insetBy(dx: -4, dy: -4) }
            let all = Array(placed.values) + names.map(\.frame)
            if !all.contains(where: { k in others.contains { $0.intersects(k) } }) {
                keyLabels.removeAll { rowTexts.contains($0.text) }
                keyLabels += names
                menu = placed["MENU"] ?? menu
                home = placed["HOME"] ?? .zero
                start = placed["START"] ?? start
                select = placed["SELECT"] ?? select
                return
            }
        }
        // Upright clamshell: beside Menu's name, the touch screen giving way a little.
        guard dsLook == .clamshell, mode != .landscape else { return }
        let k = Self.square(center: candidates[0], side: key)
        let name = Self.label("HOME", beside: k, size: size)
        home = k
        keyLabels.append(name)
        keepClearOfTouchScreen(gap: 5)
    }

    /// Room under a small round key for its printed name.
    static let dsKeyLabel: CGFloat = 14

    /// Width over height of the top screen: 4:3 on the DS, 5:3 on the 3DS. The touch screen is 4:3 on both.
    static func topScreenAspect(threeDS: Bool) -> CGFloat { threeDS ? 5.0 / 3.0 : 4.0 / 3.0 }

    /// A, B, X and Y in a diamond round `centre`.
    mutating func placeFaceKeys(centre: CGPoint, reach: CGFloat, key: CGFloat) {
        a = Self.square(center: CGPoint(x: centre.x + reach, y: centre.y), side: key)
        b = Self.square(center: CGPoint(x: centre.x, y: centre.y + reach), side: key)
        x = Self.square(center: CGPoint(x: centre.x, y: centre.y - reach), side: key)
        y = Self.square(center: CGPoint(x: centre.x - reach, y: centre.y), side: key)
    }

    // MARK: Clamshell

    // The clamshell follows reference layouts in screenshot pixels, one for each of the
    // foldable's four shapes; positions map by fractions of the display, sizes by its scale.
    // They give way only to the folded foldable's camera, the home indicator and the
    // display's rounded corners.

    /// Reference pixels to points on this display.
    private struct Reference {
        let image: CGSize, size: CGSize
        var sx: CGFloat { size.width / image.width }
        var sy: CGFloat { size.height / image.height }
        var k: CGFloat { min(sx, sy) }
        func x(_ v: CGFloat) -> CGFloat { v * sx }
        func y(_ v: CGFloat) -> CGFloat { v * sy }
        func rect(_ x0: CGFloat, _ y0: CGFloat, _ x1: CGFloat, _ y1: CGFloat) -> CGRect {
            CGRect(x: x(x0), y: y(y0), width: x(x1) - x(x0), height: y(y1) - y(y0))
        }
        func point(_ px: CGFloat, _ py: CGFloat) -> CGPoint { CGPoint(x: x(px), y: y(py)) }
        /// A round control of `diameter` reference pixels centred on a reference point.
        func round(_ px: CGFloat, _ py: CGFloat, _ diameter: CGFloat) -> CGRect {
            SkinLayout.square(center: point(px, py), side: diameter * k)
        }
    }

    /// The largest rect of `aspect` (width over height) centred in `rect`.
    static func fit(_ aspect: CGFloat, in rect: CGRect) -> CGRect {
        let width = min(rect.width, rect.height * aspect), height = width / aspect
        return CGRect(x: rect.midX - width / 2, y: rect.midY - height / 2, width: width, height: height)
    }

    /// Names printed to the right of Menu, Start and Select.
    /// All three the same size, small enough that the longest ends a margin in from the edge;
    /// Start's and Select's start in one column, each centred on its key.
    private mutating func labelClamshellKeys(size: CGFloat) {
        var size = size
        func make() -> [KeyLabel] { [("MENU", menu), ("START", start), ("SELECT", select)].map { Self.label($0, beside: $1, size: size) } }
        while make().contains(where: { $0.frame.maxX > displaySize.width - 8 }), size > 7 { size -= 0.5 }
        keyLabels = make()
    }

    /// The 3DS's left column: the circle pad where the DS has its d-pad, the d-pad under it,
    /// sharing the room down to `bottom`.
    private mutating func stackCirclePad(in slot: CGRect, bottom: CGFloat, gap: CGFloat) {
        // The same size, one over the other on the same centre line, as on the handheld.
        let side = min(slot.width, (bottom - slot.minY - gap) / 2).rounded(.down)
        let top = slot.minY + max(0, (bottom - slot.minY - gap - 2 * side) / 2)
        circlePad = Self.square(center: CGPoint(x: slot.midX, y: top + side / 2), side: side)
        dpad = Self.square(center: CGPoint(x: slot.midX, y: circlePad.maxY + gap + side / 2), side: side)
    }

    /// Upright on the foldable: Menu, Home, Select and Start in one row under the touch
    /// screen, all one size, Menu and Home mirroring Select and Start about the middle,
    /// each named centred under it.
    private mutating func placeKeyRowUnderTouchScreen(key: CGFloat, labelSize: CGFloat, floor: CGFloat) {
        let w = displaySize.width, labelHeight = labelSize + 4
        let rowHeight = key + 2 + labelHeight
        let top = lowerBezel.maxY + 5
        let rowTop = top + max(0, (floor - top - rowHeight) / 2)
        let y = rowTop + key / 2
        // A compact group: neighbouring keys just far enough apart for their names.
        let pitch = max(key, Self.dsLabelWidth("SELECT", size: labelSize)) + 10
        let inner = pitch / 2, outer = pitch * 1.5
        menu = Self.square(center: CGPoint(x: w / 2 - outer, y: y), side: key)
        home = Self.square(center: CGPoint(x: w / 2 - inner, y: y), side: key)
        select = Self.square(center: CGPoint(x: w / 2 + inner, y: y), side: key)
        start = Self.square(center: CGPoint(x: w / 2 + outer, y: y), side: key)
        keyLabels = [("MENU", menu), ("HOME", home), ("SELECT", select), ("START", start)].map { name, k in
            let width = Self.dsLabelWidth(name, size: labelSize)
            return KeyLabel(text: name, frame: CGRect(x: k.midX - width / 2, y: k.maxY + 2, width: width, height: labelHeight),
                            size: labelSize)
        }
    }

    // MARK: Clamshell, upright

    private mutating func layoutClamshellPortrait(size: CGSize, insets: UIEdgeInsets, threeDS: Bool) {
        dsLook = .clamshell
        let open = min(size.width, size.height) >= 560
        let ref = Reference(image: open ? CGSize(width: 1615, height: 2296) : CGSize(width: 1398, height: 2034), size: size)
        let topAspect = Self.topScreenAspect(threeDS: threeDS)
        let bottom = size.height - insets.bottom

        // Lid, hinge (with its two seams) and lower half, edge to edge across the display:
        // the lid from the top, the lower half to the bottom, the hinge between.
        if open {
            hinge = ref.rect(0, 1115, 1615, 1180)
            hingeSeams = [ref.x(287), ref.x(1329)]
        } else {
            hinge = ref.rect(0, 990, 1398, 1045)
            hingeSeams = [ref.x(248), ref.x(1150)]
        }
        lid = CGRect(x: 0, y: 0, width: size.width, height: hinge.minY - 2)
        base = CGRect(x: 0, y: hinge.maxY + 2, width: size.width, height: size.height - hinge.maxY - 2)
        wordmark = CGRect(x: hinge.midX - 90, y: hinge.minY + 2, width: 180, height: hinge.height - 4)

        // The top screen, centred and as large as the lid allows; on the folded foldable it
        // runs up under the camera (the lid there has room for a bigger screen than the
        // reference's), clear of the status area on the open one.
        var topSlot = open ? ref.rect(120, 40, 1495, 1072) : ref.rect(70, 25, 1328, 965)
        if topSlot.minY < insets.top { topSlot = CGRect(x: topSlot.minX, y: insets.top, width: topSlot.width, height: topSlot.maxY - insets.top) }
        upperScreen = Self.fit(topAspect, in: topSlot)
        let frame = 10 * ref.k
        upperBezel = upperScreen.insetBy(dx: -frame, dy: -frame)

        // Speaker grilles beside it, in the middle of the strip of lid each side, a small
        // mark under each.
        let grille = open ? (top: 530.0, bottom: 585.0, mark: 890.0) : (top: 480.0, bottom: 525.0, mark: 795.0)
        let grilleX = [upperBezel.minX / 2, (upperBezel.maxX + size.width) / 2]
        speakers = grilleX.map { centre in
            let height = ref.y(CGFloat(grille.bottom - grille.top)), width = min(height * 0.62, upperBezel.minX - 6)
            return CGRect(x: centre - width / 2, y: ref.y(CGFloat(grille.top)), width: width, height: height)
        }
        speakerMarks = grilleX.map { SkinLayout.square(center: CGPoint(x: $0, y: ref.y(CGFloat(grille.mark))), side: 14 * ref.k) }

        // Power and charge lights with the holes between, named below.
        let leds = open ? (power: 647.0, charge: 967.0, y: 1280.0) : (power: 560.0, charge: 837.0, y: 1132.0)
        ledRow = CGRect(x: ref.x(CGFloat(leds.power)), y: ref.y(CGFloat(leds.y)) - 4,
                        width: ref.x(CGFloat(leds.charge - leds.power)), height: 8)
        let dot = Self.lightDot
        powerLight = Self.square(center: CGPoint(x: ledRow.minX, y: ledRow.midY), side: dot)
        chargeLight = Self.square(center: CGPoint(x: ledRow.maxX, y: ledRow.midY), side: dot)
        lightLabels = [("POWER", powerLight), ("CHARGE", chargeLight)].map { name, light in
            KeyLabel(text: name, frame: CGRect(x: light.midX - 25, y: light.maxY + 3, width: 50, height: 9), size: Self.lightLabelSize)
        }

        // The touch screen, L and R, the d-pad and keys, Menu, Start and Select.
        let lowerSlot = open ? ref.rect(345, 1358, 1270, 2055) : ref.rect(297, 1198, 1102, 1805)
        lowerScreen = Self.fit(4.0 / 3.0, in: lowerSlot)
        lowerBezel = lowerScreen.insetBy(dx: -frame, dy: -frame)
        if open {
            l = ref.rect(38, 1372, 333, 1490)
            r = ref.rect(1282, 1372, 1577, 1490)
            placeKeyRowUnderTouchScreen(key: (65 * ref.k).rounded(), labelSize: 11, floor: bottom - 2)
            placeFaceKeys(centre: ref.point(1429, 1680), reach: 88 * ref.k, key: 108 * ref.k)
            let slot = ref.rect(42, 1528, 328, 1814)
            if threeDS {
                stackCirclePad(in: CGRect(x: slot.minX, y: l.maxY + 10, width: slot.width, height: 0),
                               bottom: menu.minY - 10, gap: 10)
            } else {
                dpad = Self.square(center: CGPoint(x: slot.midX, y: slot.midY), side: slot.width)
            }
        } else {
            l = ref.rect(33, 1212, 290, 1312)
            r = ref.rect(1108, 1212, 1365, 1312)
            placeKeyRowUnderTouchScreen(key: (57 * ref.k).rounded(), labelSize: 10, floor: bottom - 2)
            placeFaceKeys(centre: ref.point(1237, 1479), reach: 76 * ref.k, key: 93 * ref.k)
            let slot = ref.rect(37, 1347, 285, 1595)
            if threeDS {
                stackCirclePad(in: CGRect(x: slot.minX, y: l.maxY + 8, width: slot.width, height: 0),
                               bottom: menu.minY - 8, gap: 6)
            } else {
                dpad = Self.square(center: CGPoint(x: slot.midX, y: slot.midY), side: slot.width)
            }
        }
        keepClearOfTouchScreen(gap: 5)
    }

    // MARK: Clamshell, on its side

    private mutating func layoutClamshellLandscape(size: CGSize, insets: UIEdgeInsets, threeDS: Bool) {
        dsLook = .clamshell
        let w = size.width
        let open = min(size.width, size.height) >= 560
        let ref = Reference(image: open ? CGSize(width: 2296, height: 1615) : CGSize(width: 2034, height: 1398), size: size)
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        let camera = Self.coverCamera(size: size, insets: insets)
        let topAspect = Self.topScreenAspect(threeDS: threeDS)
        let bottom = size.height - insets.bottom

        // The wordmark top centre, the power light top right.
        let header = open ? (wordmark: 87.0, led: CGPoint(x: 2222, y: 85)) : (wordmark: 100.0, led: CGPoint(x: 1948, y: 97))
        wordmark = CGRect(x: w / 2 - 90, y: ref.y(CGFloat(header.wordmark)) - 11, width: 180, height: 22)
        let led = ref.point(header.led.x, header.led.y)
        // Both lights, each named to its left, ending where the reference's light is.
        let row = Self.lightRow(endingAt: led.x + 4, midY: led.y)
        let shift = Self.insideCorners(row.frame, size: size, radius: corner).minX - row.frame.minX
        (powerLight, chargeLight, lightLabels) = Self.shifted(row, by: shift)
        ledRow = row.frame.offsetBy(dx: shift, dy: 0)

        // The screens side by side, the divider between them where the reference has it.
        let screenArea = open ? ref.rect(42, 165, 2255, 988) : ref.rect(52, 185, 1982, 860)
        let divider = ref.x(open ? 1148 : 1017)
        let gap = ref.x(open ? 37 : 146)
        // L and R under the outer ends of the screens.
        let shoulders = open ? (l: ref.rect(108, 1000, 418, 1113), r: ref.rect(1862, 1000, 2172, 1113))
                             : (l: ref.rect(67, 865, 390, 955), r: ref.rect(1615, 865, 1938, 955))
        l = shoulders.l
        r = shoulders.r
        let frame = 10 * ref.k
        // The screens, and the glass round them, stop a small gap short of L and R.
        let shoulderTop = min(l.minY, r.minY) - 5 - frame
        let area = CGRect(x: screenArea.minX, y: screenArea.minY, width: screenArea.width,
                          height: min(screenArea.maxY, shoulderTop) - screenArea.minY)
        func placeScreens(_ area: CGRect) {
            if threeDS {
                // The 3DS's wide top screen and 4:3 touch screen across the same width.
                let s = min(area.height, (area.width - gap) / (topAspect + 4.0 / 3.0))
                upperScreen = CGRect(x: area.midX - (s * (topAspect + 4.0 / 3.0) + gap) / 2, y: area.midY - s / 2,
                                     width: s * topAspect, height: s)
                lowerScreen = CGRect(x: upperScreen.maxX + gap, y: upperScreen.minY, width: s * 4 / 3, height: s)
            } else {
                upperScreen = Self.fit(4.0 / 3.0, in: CGRect(x: area.minX, y: area.minY, width: divider - gap / 2 - area.minX,
                                                             height: area.height))
                lowerScreen = Self.fit(4.0 / 3.0, in: CGRect(x: divider + gap / 2, y: area.minY, width: area.maxX - divider - gap / 2,
                                                             height: area.height))
            }
        }
        // Centred and full size even where the folded foldable's camera sits over a corner.
        placeScreens(area)
        // The d-pad and keys below; Menu right of the d-pad, Start over Select left of the keys.
        upperBezel = upperScreen.insetBy(dx: -frame, dy: -frame)
        lowerBezel = lowerScreen.insetBy(dx: -frame, dy: -frame)
        panel = upperBezel.union(lowerBezel)

        let keyCircle: CGFloat = open ? 55 : 48
        if open {
            menu = ref.round(542, 1383, keyCircle)
            start = ref.round(1626, 1264, keyCircle)
            select = ref.round(1626, 1383, keyCircle)
            placeFaceKeys(centre: ref.point(2017, 1340), reach: 108 * ref.k, key: 135 * ref.k)
            dpad = ref.rect(70, 1137, 456, 1522)
        } else {
            menu = ref.round(511, 1212, keyCircle)
            start = ref.round(1423, 1080, keyCircle)
            select = ref.round(1423, 1212, keyCircle)
            placeFaceKeys(centre: ref.point(1775, 1127), reach: 95 * ref.k, key: 120 * ref.k)
            dpad = ref.rect(55, 985, 401, 1331)
        }
        dpad = Self.square(center: CGPoint(x: dpad.midX, y: dpad.midY), side: min(dpad.width, dpad.height))
        // Above the home indicator and clear of L: the d-pad gives up a little size if it must.
        if dpad.maxY > bottom - 2 {
            let top = max(dpad.minY - (dpad.maxY - (bottom - 2)), l.maxY + 4)
            let side = min(dpad.width, bottom - 2 - top)
            dpad = CGRect(x: dpad.midX - side / 2, y: bottom - 2 - side, width: side, height: side)
        }
        if threeDS {
            // The circle pad where the DS has its d-pad, the d-pad beside it, Menu beyond.
            // The circle pad where the DS has its d-pad, the d-pad the same size beside it,
            // level with it; Menu beyond.
            let side = (dpad.width * 0.88).rounded()
            circlePad = Self.square(center: CGPoint(x: dpad.minX + side / 2, y: dpad.midY), side: side)
            dpad = Self.square(center: CGPoint(x: circlePad.maxX + 12 + side / 2, y: circlePad.midY), side: side)
            menu = Self.square(center: CGPoint(x: dpad.maxX + 14 + menu.width / 2, y: menu.midY), side: menu.width)
        }
        // Keys clear of the folded foldable's camera, moved in only as far as needed.
        if let camera {
            let room = camera.insetBy(dx: -2, dy: -2)
            var shift: CGFloat = 0
            while [a, b, x, y].contains(where: { $0.offsetBy(dx: -shift, dy: 0).intersects(room) }), shift < 80 { shift += 1 }
            // Start and Select keep their place beside the keys.
            a.origin.x -= shift
            b.origin.x -= shift
            x.origin.x -= shift
            y.origin.x -= shift
            start.origin.x -= shift
            select.origin.x -= shift
        }
        labelClamshellKeys(size: open ? 11 : 10)
    }

    /// The gap between two rectangles (0 where they touch or overlap).
    static func gap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        max(a.minX - b.maxX, b.minX - a.maxX, a.minY - b.maxY, b.minY - a.maxY, 0)
    }

    /// The controls round the touch screen, with their names.
    var controlsBesideScreens: [CGRect] {
        ([l, r, dpad, circlePad, a, b, x, y, start, select, menu, home] + keyLabels.map(\.frame)).filter { !$0.isEmpty }
    }

    /// Upright: the touch screen shrinks, about its centre, until its glass is `gap` clear of
    /// every control beside it.
    private mutating func keepClearOfTouchScreen(gap: CGFloat) {
        let frame = lowerScreen.minX - lowerBezel.minX
        while controlsBesideScreens.contains(where: { Self.gap($0, lowerBezel) < gap }), lowerScreen.width > 120 {
            lowerScreen = Self.fit(4.0 / 3.0, in: lowerScreen.insetBy(dx: 1, dy: 0.75))
            lowerBezel = lowerScreen.insetBy(dx: -frame, dy: -frame)
        }
    }

    // MARK: Compact, upright

    /// The font Menu, Start and Select are named in on the compact pad.
    static let dsLabelFont = UIFont.systemFont(ofSize: 12, weight: .semibold)
    static let dsLabelKern: CGFloat = 0.6
    static let dsLabelHeight: CGFloat = 16

    // MARK: Power and charge lights

    static let lightDot: CGFloat = 6
    static let lightLabelSize: CGFloat = 7
    static let lightFont = UIFont.systemFont(ofSize: 7, weight: .bold)

    static func lightLabelWidth(_ text: String) -> CGFloat {
        ceil((text as NSString).size(withAttributes: [.font: lightFont, .kern: 1]).width) + 1
    }

    typealias LightRow = (power: CGRect, charge: CGRect, labels: [KeyLabel], frame: CGRect)

    /// "CHARGE ●  POWER ●": each light named to its left, the row ending at `end`.
    static func lightRow(endingAt end: CGFloat, midY: CGFloat) -> LightRow {
        let dot = lightDot, h: CGFloat = 9
        let power = square(center: CGPoint(x: end - dot / 2, y: midY), side: dot)
        let powerName = CGRect(x: power.minX - 4 - lightLabelWidth("POWER"), y: midY - h / 2, width: lightLabelWidth("POWER"), height: h)
        let charge = square(center: CGPoint(x: powerName.minX - 10 - dot / 2, y: midY), side: dot)
        let chargeName = CGRect(x: charge.minX - 4 - lightLabelWidth("CHARGE"), y: midY - h / 2, width: lightLabelWidth("CHARGE"), height: h)
        let labels = [KeyLabel(text: "POWER", frame: powerName, size: lightLabelSize),
                      KeyLabel(text: "CHARGE", frame: chargeName, size: lightLabelSize)]
        let frame = CGRect(x: chargeName.minX, y: midY - h / 2, width: end - chargeName.minX, height: h)
        return (power, charge, labels, frame)
    }

    static func shifted(_ row: LightRow, by dx: CGFloat) -> (CGRect, CGRect, [KeyLabel]) {
        (row.power.offsetBy(dx: dx, dy: 0), row.charge.offsetBy(dx: dx, dy: 0),
         row.labels.map { KeyLabel(text: $0.text, frame: $0.frame.offsetBy(dx: dx, dy: 0), size: $0.size) })
    }

    /// The compact pad's lights: centred across, in the first gap clear of everything else
    /// (between the controls and the bottom row, or between the screens and the controls).
    private mutating func placeCompactLights(insets: UIEdgeInsets) {
        let w = displaySize.width
        let taken = ([upperBezel, lowerBezel, l, r, dpad, circlePad, a, b, x, y, menu, home, start, select]
                     + keyLabels.map(\.frame)).filter { !$0.isEmpty }
        let controlsBottom = [dpad, circlePad, a, b, x, y].filter { !$0.isEmpty }.map(\.maxY).max() ?? 0
        let controlsTop = [dpad, circlePad, a, b, x, y].filter { !$0.isEmpty }.map(\.minY).min() ?? 0
        let rowTop = [menu, start, select].filter { !$0.isEmpty }.map(\.minY).min() ?? displaySize.height
        let tabsBottom = max(l.maxY, r.maxY, lowerBezel.maxY, upperBezel.maxY)
        var ys = [(controlsBottom + rowTop) / 2, (tabsBottom + controlsTop) / 2]
        if landscape { ys = [(tabsBottom + rowTop) / 2] + ys }
        let width = Self.lightRow(endingAt: 0, midY: 0).frame.width
        let rows = ys.map { Self.lightRow(endingAt: w / 2 + width / 2, midY: $0) }
        let fits = { (row: LightRow) in
            row.frame.minY >= insets.top + 2 && row.frame.maxY <= displaySize.height - insets.bottom
                && !taken.contains { $0.intersects(row.frame.insetBy(dx: -3, dy: -3)) }
        }
        let row = rows.first(where: fits) ?? rows[0]
        (powerLight, chargeLight, lightLabels) = Self.shifted(row, by: 0)
        ledRow = row.frame
    }

    /// How wide a key's printed name is.
    static func dsLabelWidth(_ text: String, size: CGFloat = 12) -> CGFloat {
        let width = (text as NSString).size(withAttributes: [.font: dsLabelFont.withSize(size), .kern: dsLabelKern]).width
        return ceil(width) + 2
    }

    /// A key's name beside it: to its right, or to its left when `before`.
    private static func label(_ text: String, beside key: CGRect, before: Bool = false, size: CGFloat = 12) -> KeyLabel {
        let width = dsLabelWidth(text, size: size), height = min(dsLabelHeight, size + 4)
        let x = before ? key.minX - 6 - width : key.maxX + 6
        return KeyLabel(text: text, frame: CGRect(x: x, y: key.midY - height / 2, width: width, height: height), size: size)
    }

    // The compact pad's proportions are set on a 393 x 852 pt phone (and 852 x 393 on its
    // side) and scale with the display; they give way only to the safe area, the folded
    // foldable's camera and the display's corners.

    private mutating func layoutCompactDSPortrait(size: CGSize, insets: UIEdgeInsets, threeDS: Bool) {
        dsLook = .compact
        let w = size.width, h = size.height
        let ux = w / 393, u = min(ux, h / 852)
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        let camera = Self.coverCamera(size: size, insets: insets)
        let topAspect = Self.topScreenAspect(threeDS: threeDS)

        // Menu, Home, Select and Start grouped in the middle just above the home indicator:
        // four equal pills, each with its name printed on it, Menu/Home mirroring Select/Start.
        let key = (18 * u).rounded(), labelSize: CGFloat = 10
        let rowY = h - max(insets.bottom + max(key, Self.dsLabelHeight) / 2, 40.3 * u)
        let pill = ["MENU", "HOME", "SELECT", "START"].map { Self.dsLabelWidth($0, size: labelSize) }.max()! + 14
        let pitch = pill + 8
        let at = { (dx: CGFloat) in CGRect(x: w / 2 + dx - pill / 2, y: rowY - key / 2, width: pill, height: key) }
        menu = at(-pitch * 1.5); home = at(-pitch / 2); select = at(pitch / 2); start = at(pitch * 1.5)
        keyLabels = [("MENU", menu), ("HOME", home), ("SELECT", select), ("START", start)].map { text, k in
            let width = Self.dsLabelWidth(text, size: labelSize), height = labelSize + 4
            return KeyLabel(text: text, frame: CGRect(x: k.midX - width / 2, y: k.midY - height / 2, width: width, height: height),
                            size: labelSize)
        }
        let rowTop = rowY - key / 2

        // The d-pad bottom left, the keys bottom right; on the 3DS the circle pad above the d-pad,
        // with the keys level with it.
        let leftX = 95.7 * ux, faceX = w - 98.6 * ux
        if threeDS {
            // The circle pad over the d-pad, the same size, on the same centre line.
            let side = (114 * u).rounded()
            dpad = inside(Self.square(center: CGPoint(x: leftX, y: rowTop - 24 * u - side / 2), side: side))
            circlePad = Self.square(center: CGPoint(x: dpad.midX, y: dpad.minY - 14 * u - side / 2), side: side)
            placeFaceKeys(centre: CGPoint(x: faceX, y: circlePad.midY + 8 * u), reach: 50 * u, key: (52 * u).rounded())
        } else {
            let dpadSide = (156.7 * u).rounded()
            dpad = inside(Self.square(center: CGPoint(x: leftX, y: rowTop - 27.7 * u - dpadSide / 2), side: dpadSide))
            placeFaceKeys(centre: CGPoint(x: faceX, y: dpad.midY), reach: 53.5 * u, key: (55 * u).rounded())
        }
        let controlsTop = [dpad, circlePad].filter { !$0.isEmpty }.map(\.minY).min() ?? dpad.minY
        let panelBottom = min(controlsTop - 24.3 * u, x.minY - 12 * u)

        // Both screens in the panel, as large as fits: the touch screen sits on L and R, the
        // top screen above it. They stay below the status bar, Dynamic Island or camera.
        let tabHeight = 32.3 * u, gap = 12 * u
        let lowerBottom = panelBottom - tabHeight
        let topLimit = max(insets.top, 18.7 * u + 2)
        var s = min(338.7 * ux / topAspect, (w - 54 * ux) / topAspect, (lowerBottom - gap - topLimit) / 2).rounded(.down)
        func place(_ s: CGFloat) {
            upperScreen = CGRect(x: (w - s * topAspect) / 2, y: lowerBottom - 2 * s - gap, width: s * topAspect, height: s)
            lowerScreen = CGRect(x: (w - s * 4 / 3) / 2, y: lowerBottom - s, width: s * 4 / 3, height: s)
        }
        place(s)
        if let camera {
            while upperScreen.intersects(camera.insetBy(dx: -4, dy: -4)), s > 80 { s -= 1; place(s) }
        }
        let frame = 3 * u
        upperBezel = upperScreen.insetBy(dx: -frame, dy: -frame)
        lowerBezel = lowerScreen.insetBy(dx: -frame, dy: -frame)
        panel = CGRect(x: 8.33 * ux, y: upperScreen.minY - 18.7 * u, width: w - 16.33 * ux,
                       height: panelBottom - (upperScreen.minY - 18.7 * u))

        // L and R under the screens' outer corners, down to the panel's edge.
        let tabWidth = upperScreen.width * 0.377
        l = CGRect(x: upperScreen.minX + u, y: lowerBottom, width: tabWidth, height: tabHeight)
        r = CGRect(x: upperScreen.maxX - u - tabWidth, y: lowerBottom, width: tabWidth, height: tabHeight)
    }

    // MARK: Compact, on its side

    private mutating func layoutCompactDSLandscape(size: CGSize, insets: UIEdgeInsets, threeDS: Bool) {
        dsLook = .compact
        let w = size.width, h = size.height
        let ux = w / 852, u = min(ux, h / 393)
        let corner = displayCorner
        let inside = { (rect: CGRect) in Self.insideCorners(rect, size: size, radius: corner) }
        // The folded foldable's camera is a small hole in one corner (not the whole side
        // iOS reports), so only that spot is kept clear.
        let camera = Self.coverCamera(size: size, insets: insets)
        let left = camera == nil ? max(insets.left, 8) : 10
        let right = w - (camera == nil ? max(insets.right, 8) : 10)
        let top = insets.top, bottom = h - max(insets.bottom, 8)
        let topAspect = Self.topScreenAspect(threeDS: threeDS)

        // The keys bottom right, the d-pad level with them bottom left.
        // A little smaller than on the pad's reference, so the screens above get more height.
        let faceKey = (44 * u).rounded(), reach = 39 * u
        let faceCentre = CGPoint(x: min(742 * ux, right - 4 - reach - faceKey / 2),
                                 y: bottom - 2 - faceKey / 2 - reach)
        placeFaceKeys(centre: faceCentre, reach: reach, key: faceKey)
        if threeDS {
            // The circle pad in the corner, the d-pad beside it.
            // The circle pad in the corner, the d-pad the same size beside it, level with it.
            let side = (100 * u).rounded()
            circlePad = inside(Self.square(center: CGPoint(x: left + 4 + side / 2, y: faceCentre.y), side: side))
            dpad = Self.square(center: CGPoint(x: circlePad.maxX + 10 * u + side / 2, y: circlePad.midY), side: side)
        } else {
            // No taller than the keys' diamond, so it stays as clear of the bottom as they are.
            let dpadSide = min(134 * u, 2 * reach + faceKey).rounded()
            dpad = inside(Self.square(center: CGPoint(x: max(109 * ux, left + 4 + dpadSide / 2), y: faceCentre.y),
                                      side: dpadSide))
        }

        // Menu, Start and Select in a row level with B, centred, each named to its right.
        let rowY = faceCentre.y + reach
        let key = (18 * u).rounded()
        let names = ["MENU", "START", "SELECT"]
        let startX = w / 2 - 24.3 * u
        let keys = [startX - 114 * u, startX, startX + 111.6 * u].map { Self.square(center: CGPoint(x: $0, y: rowY), side: key) }
        (menu, start, select) = (keys[0], keys[1], keys[2])
        keyLabels = zip(names, keys).map { Self.label($0, beside: $1) }

        // The screens side by side from the top, as large as fits clear of the controls,
        // with L and R hanging under their inner corners.
        let gap = 14 * u, tabHeight = 37.7 * u, tabWidth = 150 * u
        let controls = [dpad, circlePad, a, b, x, y].filter { !$0.isEmpty } + keyLabels.map(\.frame) + [menu, start, select]
        // The screens' frames start a little below the top edge, so they're drawn whole.
        let frame = 3 * u
        let screenTop = top + frame + 4 * u
        func place(_ s: CGFloat) {
            let total = s * topAspect + gap + s * 4 / 3
            upperScreen = CGRect(x: (w - total) / 2, y: screenTop, width: s * topAspect, height: s)
            lowerScreen = CGRect(x: upperScreen.maxX + gap, y: screenTop, width: s * 4 / 3, height: s)
            l = CGRect(x: upperScreen.maxX - tabWidth, y: upperScreen.maxY, width: tabWidth, height: tabHeight)
            r = CGRect(x: lowerScreen.minX, y: lowerScreen.maxY, width: tabWidth, height: tabHeight)
        }
        func clear() -> Bool {
            let taken = [upperScreen, lowerScreen].map { $0.insetBy(dx: 0, dy: -4) } + [l, r]
            return !taken.contains { area in controls.contains { $0.intersects(area) } }
                && camera.map { c in ![upperScreen, lowerScreen].contains { $0.intersects(c.insetBy(dx: -4, dy: -4)) } } ?? true
                && [upperScreen, lowerScreen].map { $0.insetBy(dx: -frame, dy: -frame) }
                    .allSatisfy { Self.insideCorners($0, size: size, radius: corner) == $0 }
        }
        var s = min(245 * u, ((right - left) - gap) / (topAspect + 4.0 / 3.0)).rounded(.down)
        place(s)
        while !clear(), s > 60 { s -= 1; place(s) }
        upperBezel = upperScreen.insetBy(dx: -frame, dy: -frame)
        lowerBezel = lowerScreen.insetBy(dx: -frame, dy: -frame)
        panel = CGRect(x: upperScreen.minX - 24.3 * u, y: 0, width: lowerScreen.maxX + 25.7 * u - (upperScreen.minX - 24.3 * u),
                       height: upperScreen.maxY + 21.7 * u)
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
