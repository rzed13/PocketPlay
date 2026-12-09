// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import UIKit
@testable import PocketPlay

/// Pins down the controller layouts that have been tuned by eye, so a change to one
/// layout can't quietly move things in another. Sizes and safe-area insets are the
/// ones measured at run time in the foldable simulator (in a game, status bar hidden).
/// The left-hand controls: the d-pad, and on 3DS the circle pad above it.
func leftGroup(_ l: SkinLayout) -> CGRect { l.circlePad.isEmpty ? l.dpad : l.dpad.union(l.circlePad) }

final class SkinLayoutTests: XCTestCase {
    // The folded foldable's cover screen on its side: the camera is top-left when iOS
    // reports the inset on the left, bottom-right when it's on the right.
    let closedSize = CGSize(width: 678, height: 466)
    let closedCameraLeft = UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)
    let closedCameraRight = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
    let closedPortraitSize = CGSize(width: 466, height: 678)
    let closedPortraitInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
    let openLandscapeSize = CGSize(width: 951, height: 669)
    let openLandscapeInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
    let phoneLandscapeSize = CGSize(width: 852, height: 393)
    let phoneLandscapeInsets = UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59)

    /// The camera hole itself (36 pt across, its centre 48 pt in from both edges), measured
    /// from simulator screenshots, independent of the layout code's own constant.
    func camera(size: CGSize, insets: UIEdgeInsets) -> CGRect {
        let c: CGPoint
        if size.width > size.height {
            c = insets.left > 0 ? CGPoint(x: 48, y: 48) : CGPoint(x: size.width - 48, y: size.height - 48)
        } else {
            c = CGPoint(x: size.width - 48, y: 48)
        }
        return CGRect(x: c.x - 18, y: c.y - 18, width: 36, height: 36)
    }

    func controls(_ l: SkinLayout) -> [(String, CGRect)] {
        [("dpad", l.dpad), ("a", l.a), ("b", l.b), ("x", l.x), ("y", l.y), ("ab", l.ab), ("l", l.l), ("r", l.r), ("menu", l.menu),
         ("home", l.home), ("select", l.select), ("start", l.start)].filter { !$0.1.isEmpty }
    }

    /// A and B, and on the pad X and Y too.
    func faceKeys(_ l: SkinLayout) -> CGRect {
        [l.a, l.b, l.x, l.y].filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
    }

    // MARK: Open landscape (skinned)

    func testOpenLandscapeShouldersAreLevelAndBelowTheCorner() {
        for (size, insets) in [(openLandscapeSize, openLandscapeInsets), (phoneLandscapeSize, phoneLandscapeInsets)] {
            let l = SkinLayout(size: size, insets: insets, platform: .gba)
            let corner = SkinLayout.displayCornerRadius(size: size, insets: insets)
            // On the open foldable they're level; on a phone each sits just above its own controls
            // (PhoneLayoutTests.testGBAShouldersSitJustAboveTheControls).
            if size == openLandscapeSize { XCTAssertEqual(l.l.minY, l.r.minY, "L and R level at \(size)") }
            XCTAssertGreaterThanOrEqual(min(l.l.minY, l.r.minY), corner, "L/R below the rounded corner at \(size)")
            if size == openLandscapeSize {
                // Open foldable: down by the controls, below the game screen.
                XCTAssertGreaterThanOrEqual(l.l.minY, l.screen.maxY, "L/R below the game screen at \(size)")
                XCTAssertLessThan(l.l.maxY, l.dpad.minY, "L above the d-pad at \(size)")
                XCTAssertLessThan(l.r.maxY, min(l.a.minY, l.b.minY), "R above A and B at \(size)")
            }
            for (name, rect) in controls(l) where name != "l" && name != "r" {
                XCTAssertFalse(l.l.intersects(rect) || l.r.intersects(rect), "L/R overlap \(name) at \(size)")
            }
            XCTAssertFalse(l.l.intersects(l.bezel) || l.r.intersects(l.bezel), "L/R overlap the screen frame at \(size)")
            print("open-landscape \(size) L \(l.l.integral) R \(l.r.integral) screen \(l.screen.integral) dpad \(l.dpad.integral) menu \(l.menu.integral)")
        }
    }

    func testOpenLandscapeControlsNearBothEdges() {
        // The DS and 3DS follow their own reference layouts (DSCoreTests).
        for platform in GamePlatform.allCases where platform != .nds && platform != .n3ds {
            let l = SkinLayout(size: openLandscapeSize, insets: openLandscapeInsets, platform: platform)
            let rightGap = openLandscapeSize.width - faceKeys(l).maxX
            // The pad's d-pad sits inside its lobe, so it's the lobe that reaches the edge.
            let leftEdge = l.hasFaceDiamond ? l.dpad.midX - l.padLobeRadius : leftGroup(l).minX
            XCTAssertLessThanOrEqual(leftEdge, 30, "\(platform) d-pad near the left edge")
            XCTAssertEqual(leftGroup(l).minX, rightGap, accuracy: 0.5, "\(platform) A/B as far in as the d-pad")
        }
    }

    /// The open foldable on its side: the d-pad, keys and shoulders a size smaller than the
    /// plain landscape rule gives, so the game gets the room; still mirrored edge to edge.
    func testOpenLandscapeControlsAreTrimmedForABiggerGame() {
        let h = openLandscapeSize.height
        // (The pad's d-pad and keys may be smaller still, to sit inside their lobes: PadLayoutTests.)
        for platform in GamePlatform.allCases where platform != .nds && platform != .n3ds && !platform.hasFourFaceButtons {
            let l = SkinLayout(size: openLandscapeSize, insets: openLandscapeInsets, platform: platform)
            XCTAssertEqual(l.dpad.width, (min(h * 0.36, 180) * SkinLayout.openLandscapeTrim).rounded(), accuracy: 1, "\(platform) d-pad")
            XCTAssertLessThanOrEqual(l.dpad.width, min(h * 0.36, 180) * 0.9, "\(platform) d-pad at least 10% smaller")
            XCTAssertGreaterThanOrEqual(l.dpad.width, min(h * 0.36, 180) * 0.85, "\(platform) d-pad at most 15% smaller")
            if !l.hasFaceDiamond {
                XCTAssertLessThanOrEqual(l.a.width, min(h * 0.17, 80) * 0.9, "\(platform) A at least 10% smaller")
            }
            if !l.l.isEmpty { XCTAssertEqual(l.l.width, l.r.width, accuracy: 0.5) }
            print("open-landscape-trim \(platform) screen \(l.screen.size) dpad \(l.dpad.width) a \(l.a.width)")
        }
    }

    // MARK: Closed landscape (skinned)

    func testClosedLandscapeMenuAndHomeTopRight() {
        for insets in [closedCameraLeft, closedCameraRight] {
            // The DS skin has its own row of Menu, Start and Select (DSLayoutTests).
            for platform in GamePlatform.allCases where platform != .nds && platform != .n3ds {
                let l = SkinLayout(size: closedSize, insets: insets, platform: platform)
                XCTAssertGreaterThan(l.menu.minX, closedSize.width * 0.75, "\(platform) menu on the right")
                XCTAssertLessThan(l.menu.maxY, closedSize.height * 0.2, "\(platform) menu at the top")
                XCTAssertEqual(l.home.midX, l.menu.midX, accuracy: 0.5, "\(platform) home under menu")
                XCTAssertGreaterThan(l.home.minY, l.menu.maxY, "\(platform) home under menu")
            }
        }
    }

    func testClosedLandscapeButtonsMirrorTheDpad() {
        for insets in [closedCameraLeft, closedCameraRight] {
            for platform in GamePlatform.allCases where platform != .nds && platform != .n3ds {
                let l = SkinLayout(size: closedSize, insets: insets, platform: platform)
                let rightGap = closedSize.width - faceKeys(l).maxX
                let abBottom = closedSize.height - max(l.a.maxY, l.b.maxY)
                XCTAssertEqual(leftGroup(l).minX, rightGap, accuracy: 0.5, "\(platform) A/B as far in as the d-pad")
                _ = abBottom
                let leftEdge = l.hasFaceDiamond ? l.dpad.midX - l.padLobeRadius : leftGroup(l).minX
                XCTAssertLessThanOrEqual(leftEdge, 20, "\(platform) d-pad near its edge")
                if platform == .gba { XCTAssertEqual(l.l.minY, l.r.minY, "L and R level") }
            }
        }
    }

    // MARK: Full screen

    func testFullScreenShouldersAreLevel() {
        for (size, insets) in [(closedSize, closedCameraLeft), (closedSize, closedCameraRight), (openLandscapeSize, openLandscapeInsets)] {
            let l = SkinLayout(size: size, insets: insets, platform: .gba, fullScreen: true)
            XCTAssertEqual(l.l.minY, l.r.minY, "L and R level at \(size) \(insets)")
            XCTAssertFalse(l.l.intersects(l.dpad), "L clear of the d-pad")
            XCTAssertFalse(l.r.intersects(l.a), "R clear of A")
            // R sits just above A, not lifted to wherever L happens to fit.
            XCTAssertEqual(l.r.maxY, l.a.minY - 22, accuracy: 0.5, "R just above A at \(size)")
            print("fullscreen \(size) L/R top \(l.l.minY) d-pad \(l.dpad.width) screen \(l.screen.size)")
        }
    }

    // MARK: D-pad level with A/B

    func testDpadCentreLevelWithButtons() {
        let cases: [(CGSize, UIEdgeInsets, Bool)] = [
            (openLandscapeSize, openLandscapeInsets, false), (openLandscapeSize, openLandscapeInsets, true),
            (phoneLandscapeSize, phoneLandscapeInsets, false), (phoneLandscapeSize, phoneLandscapeInsets, true),
            (closedSize, closedCameraLeft, false), (closedSize, closedCameraRight, false),
            (closedSize, closedCameraLeft, true), (closedSize, closedCameraRight, true)]
        for (size, insets, fullScreen) in cases {
            for platform in GamePlatform.allCases where fullScreen || (platform != .nds && platform != .n3ds) {
                let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: fullScreen)
                let keys = [l.a, l.b, l.x, l.y, l.ab].filter { !$0.isEmpty }.reduce(CGRect.null) { $0.union($1) }
                XCTAssertEqual(leftGroup(l).midY, keys.midY, accuracy: 2, "\(platform) d-pad level with A/B at \(size) fs=\(fullScreen)")
                XCTAssertLessThanOrEqual(l.dpad.maxY, size.height - max(insets.bottom, 8), "\(platform) d-pad inside the safe area at \(size)")
                if platform == .gba {
                    // Level on the foldables; on a phone each sits just above its own controls.
                    if !SkinLayout.isRegularPhone(size: size) {
                        XCTAssertEqual(l.l.minY, l.r.minY, "L/R level at \(size) fs=\(fullScreen)")
                    }
                    XCTAssertLessThan(l.l.maxY, l.dpad.minY, "L above the d-pad at \(size) fs=\(fullScreen)")
                    XCTAssertLessThan(l.r.maxY, min(l.a.minY, l.b.minY), "R above A/B at \(size) fs=\(fullScreen)")
                }
                if platform == .gba { print("level \(size) fs=\(fullScreen) dpad \(l.dpad.integral) a \(l.a.integral) b \(l.b.integral) screen \(l.screen.size)") }
            }
        }
    }

    // MARK: Camera

    func testNothingOverTheClosedCamera() {
        var cases = [(closedSize, closedCameraLeft, false), (closedSize, closedCameraRight, false),
                     (closedSize, closedCameraLeft, true), (closedSize, closedCameraRight, true),
                     (closedPortraitSize, closedPortraitInsets, false)]
        for (size, insets, fullScreen) in cases {
            let hole = camera(size: size, insets: insets)
            for platform in GamePlatform.allCases {
                let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: fullScreen)
                for (name, rect) in controls(l) {
                    XCTAssertFalse(rect.intersects(hole), "\(platform) \(name) over the camera at \(size) fs=\(fullScreen)")
                }
                // The skinned game picture stays clear too; full screen lets the camera sit
                // over the picture's corner, as on a punch-hole phone.
                // The DS and 3DS run their top screen under the camera, as asked, to make it bigger.
                if !fullScreen && !platform.hasTouchScreen {
                    XCTAssertFalse(l.screen.intersects(hole), "\(platform) picture under the camera at \(size)")
                }
            }
        }
    }

    /// Open foldable held upright: the game runs edge to edge across the top, using the
    /// display's own frame as its bezel, with its top corners following the display's curve.
    func testOpenPortraitScreenIsEdgeToEdge() {
        let size = CGSize(width: 669, height: 951)
        // The DS's two stacked screens are too tall to span the width; DSLayoutTests covers them.
        for platform in GamePlatform.allCases where !platform.hasTouchScreen {
            let layout = SkinLayout(size: size, insets: UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0), platform: platform)
            XCTAssertEqual(layout.screen.minY, 0, "\(platform)")
            XCTAssertEqual(layout.screen.width, size.width, "\(platform)")
            let aspect = platform.screenAspect
            XCTAssertEqual(layout.screen.width / layout.screen.height, aspect, accuracy: 0.001, "\(platform)")
            XCTAssertEqual(layout.screenTopCornerRadius, SkinLayout.foldableDisplayCornerRadius)
            XCTAssertEqual(layout.bezel.maxY - layout.screen.maxY, 4, accuracy: 0.5, "thin edge below the game")
            // Everything else stays on the display, below the game.
            for control in [layout.dpad, layout.a, layout.b, layout.x, layout.y, layout.start, layout.select, layout.l, layout.r] where !control.isEmpty {
                XCTAssertGreaterThan(control.minY, layout.screen.maxY, "\(platform)")
                XCTAssertLessThanOrEqual(control.maxY, size.height - 16, "\(platform)")
            }
        }
    }
}

/// The SNES pad: a diamond of four keys the d-pad's size, mirroring it, in every display shape.
final class PadLayoutTests: XCTestCase {
    let shapes: [(String, CGSize, UIEdgeInsets, Bool)] = [
        ("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), false),
        ("closed landscape, camera left", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0), false),
        ("closed landscape, camera right", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), false),
        ("closed full screen", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0), true),
        ("open portrait", CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0), false),
        ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), false),
        ("open full screen", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), true),
        ("phone portrait", CGSize(width: 393, height: 852), UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0), false),
        ("phone landscape", CGSize(width: 852, height: 393), UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59), false),
        ("phone full screen", CGSize(width: 852, height: 393), UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59), true),
    ]

    /// L centred over the d-pad's lobe and R over the keys', the same size and height; the
    /// d-pad and the keys wholly inside their lobes with an even rim.
    func testShouldersCentredAndControlsInsideTheirLobes() {
        for (name, size, insets, full) in shapes where !full {
            let l = SkinLayout(size: size, insets: insets, platform: .snes)
            if l.phonePortrait { continue }
            let (left, right) = l.padLobeCentres
            XCTAssertEqual(l.l.midX, left.x, accuracy: 1, "\(name): L over the d-pad")
            XCTAssertEqual(l.r.midX, right.x, accuracy: 1, "\(name): R over the keys")
            XCTAssertEqual(l.l.width, l.r.width, accuracy: 0.5, "\(name): L and R the same size")
            XCTAssertEqual(l.l.minY, l.r.minY, accuracy: 0.5, "\(name): L and R level")
            XCTAssertEqual(left.y, right.y, accuracy: 1, "\(name): the lobes level, so L and R as far from them")
            let inner = l.padLobeRadius * (1 - 2 * SkinLayout.padLobeMargin) + 0.5
            XCTAssertLessThanOrEqual(l.dpad.width * SkinLayout.crossReach, inner, "\(name): d-pad inside its lobe")
            for k in [l.a, l.b, l.x, l.y] {
                XCTAssertLessThanOrEqual(hypot(k.midX - right.x, k.midY - right.y) + k.width / 2, inner, "\(name): key inside its lobe")
            }
        }
    }

    func testDiamondMirrorsTheDpad() {
        for (name, size, insets, full) in shapes {
            let l = SkinLayout(size: size, insets: insets, platform: .snes, fullScreen: full)
            XCTAssertTrue(l.hasFaceDiamond)
            XCTAssertTrue(l.ab.isEmpty, "\(name): no A+B key on the pad")
            // The diamond: X above, B below, Y left, A right, around one centre.
            XCTAssertEqual(l.x.midX, l.b.midX, accuracy: 0.5, name)
            XCTAssertEqual(l.y.midY, l.a.midY, accuracy: 0.5, name)
            XCTAssertLessThan(l.x.midY, l.y.midY, name)
            XCTAssertGreaterThan(l.b.midY, l.a.midY, name)
            XCTAssertGreaterThan(l.a.midX, l.x.midX, name)
            XCTAssertLessThan(l.y.midX, l.x.midX, name)
            // Same size as the d-pad, level with it, and as far from its edge.
            // (Upright on a phone the keys follow the reference layout instead: PhoneLayoutTests.)
            let keys = [l.a, l.b, l.x, l.y].reduce(CGRect.null) { $0.union($1) }
            XCTAssertEqual(keys.midY, l.dpad.midY, accuracy: 1, name)
            if !l.phonePortrait {
                XCTAssertEqual(keys.width, l.dpad.width, accuracy: 1, name)
                XCTAssertEqual(size.width - keys.maxX, l.dpad.minX, accuracy: 1, name)
            }
            // No key touches another control, and everything is on the display.
            let named: [(String, CGRect)] = [("dpad", l.dpad), ("a", l.a), ("b", l.b), ("x", l.x), ("y", l.y),
                                             ("l", l.l), ("r", l.r), ("select", l.select), ("start", l.start),
                                             ("menu", l.menu), ("home", l.home)]
            for (i, (first, a)) in named.enumerated() {
                XCTAssertTrue(l.bounds.contains(a), "\(name): \(first) off the display")
                for (second, b) in named[(i + 1)...] {
                    // The face keys are round: they may share a corner of their squares.
                    let round = Set(["a", "b", "x", "y"])
                    if round.contains(first) && round.contains(second) {
                        XCTAssertGreaterThanOrEqual(hypot(a.midX - b.midX, a.midY - b.midY), (a.width + b.width) / 2 + 4,
                                                    "\(name): \(first) touches \(second)")
                    } else {
                        XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                    }
                }
                if !full && first != "l" && first != "r" {
                    XCTAssertFalse(a.intersects(l.screen), "\(name): \(first) over the game")
                }
            }
            XCTAssertEqual(l.screen.width / l.screen.height, 8.0 / 7.0, accuracy: 0.01, name)
            XCTAssertTrue(l.speaker.isEmpty && l.led.isEmpty, "\(name): the pad has no speaker or light")
        }
    }

    /// The pad's lobes clear every other control and the screen, both the same size; the
    /// keys spaced evenly: L as far above the d-pad as R above X, Select and Start (and Menu
    /// and Home when in a row) mirrored about the middle, and nothing touching their names.
    func testPadLobesAndSpacingAreEven() {
        for (name, size, insets, full) in shapes where !full {
            let l = SkinLayout(size: size, insets: insets, platform: .snes)
            // Upright on a phone the pad has the reference panel, without lobes.
            if l.phonePortrait { continue }
            let (left, right) = l.padLobeCentres
            XCTAssertGreaterThan(l.padLobeRadius, l.dpad.width * 0.5, "\(name): a rim round the d-pad")
            for obstacle in l.padLobeObstacles {
                XCTAssertGreaterThanOrEqual(SkinLayout.distance(from: left, to: obstacle), l.padLobeRadius + 2, "\(name): left lobe touches \(obstacle)")
                XCTAssertGreaterThanOrEqual(SkinLayout.distance(from: right, to: obstacle), l.padLobeRadius + 2, "\(name): right lobe touches \(obstacle)")
            }
            XCTAssertEqual(l.dpad.minY - l.l.maxY, l.x.minY - l.r.maxY, accuracy: 1, "\(name): L and R as far above the d-pad and keys")
            XCTAssertEqual(l.l.width, l.r.width, accuracy: 0.5, name)
            XCTAssertEqual(l.l.minX, size.width - l.r.maxX, accuracy: 1, "\(name): L and R mirrored")
            let middle = (left.x + right.x) / 2
            XCTAssertEqual((l.select.minX + l.start.maxX) / 2, middle, accuracy: 1, "\(name): Select and Start centred")
            XCTAssertEqual(l.select.midY, l.start.midY, accuracy: 0.5, name)
            if abs(l.menu.midY - l.home.midY) < 0.5 {
                XCTAssertEqual((l.menu.minX + l.home.maxX) / 2, size.width / 2, accuracy: 1, "\(name): Menu and Home centred")
            }
            // Select and Start carry their names underneath.
            let named = [("select", l.select.union(l.select.offsetBy(dx: 0, dy: 17))), ("start", l.start.union(l.start.offsetBy(dx: 0, dy: 17))),
                         ("menu", l.menuLabel.isEmpty ? l.menu : l.menu.union(l.menuLabel)),
                         ("home", l.homeLabel.isEmpty ? l.home : l.home.union(l.homeLabel)), ("l", l.l), ("r", l.r),
                         ("dpad", l.dpad), ("keys", [l.a, l.b, l.x, l.y].reduce(CGRect.null) { $0.union($1) }), ("wordmark", l.wordmark)]
                .filter { !$0.1.isEmpty }
            for (i, (first, a)) in named.enumerated() {
                for (second, b) in named[(i + 1)...] {
                    XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                }
            }
        }
    }

    func testEditLayoutKnowsXAndY() {
        let l = SkinLayout(size: CGSize(width: 466, height: 678), insets: .zero, platform: .snes)
        XCTAssertTrue(l.controls.contains(.x) && l.controls.contains(.y))
        let gb = SkinLayout(size: CGSize(width: 466, height: 678), insets: .zero, platform: .gb)
        XCTAssertFalse(gb.controls.contains(.x) || gb.controls.contains(.y))
        var custom = CustomTouchLayout()
        custom.frames["x"] = CGRect(x: 300, y: 400, width: 60, height: 60)
        XCTAssertEqual(l.applying(custom).x, CGRect(x: 300, y: 400, width: 60, height: 60))
    }

    /// Bigger is better: the SNES picture uses at least as much of the display as the GBA's.
    func testPictureIsAsLargeAsTheOtherConsoles() {
        for (name, size, insets, full) in shapes {
            let snes = SkinLayout(size: size, insets: insets, platform: .snes, fullScreen: full)
            let gbc = SkinLayout(size: size, insets: insets, platform: .gbc, fullScreen: full)
            // (The folded foldable upright gives the Game Boy's near-square picture extra room.)
            XCTAssertGreaterThanOrEqual(snes.screen.height, gbc.screen.height * 0.85, name)
        }
    }
}

/// Regular iPhones: a home-button phone, a notch, a Dynamic Island and the biggest Pro Max,
/// with the safe areas iOS gives a game (status bar hidden).
final class PhoneLayoutTests: XCTestCase {
    struct Phone { let name: String; let size: CGSize; let portrait: UIEdgeInsets; let landscape: UIEdgeInsets; let cutout: CGSize }
    static let phones = [
        Phone(name: "SE", size: CGSize(width: 375, height: 667), portrait: .zero, landscape: .zero, cutout: .zero),
        Phone(name: "mini", size: CGSize(width: 375, height: 812), portrait: UIEdgeInsets(top: 50, left: 0, bottom: 34, right: 0),
              landscape: UIEdgeInsets(top: 0, left: 50, bottom: 21, right: 50), cutout: CGSize(width: 210, height: 32)),
        Phone(name: "17", size: CGSize(width: 402, height: 874), portrait: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
              landscape: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), cutout: CGSize(width: 126, height: 37)),
        Phone(name: "Pro Max", size: CGSize(width: 440, height: 956), portrait: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0),
              landscape: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), cutout: CGSize(width: 126, height: 37)),
    ]

    func testControlsClearTheCutoutHomeIndicatorAndEachOther() {
        for phone in Self.phones {
            let landscapeSize = CGSize(width: phone.size.height, height: phone.size.width)
            let shapes: [(String, CGSize, UIEdgeInsets, Bool)] = [
                ("portrait", phone.size, phone.portrait, false),
                ("landscape", landscapeSize, phone.landscape, false),
                ("full screen", landscapeSize, phone.landscape, true),
            ]
            for (orientation, size, insets, full) in shapes {
                // The notch or island: top centre upright, the left side turned.
                let cutout = phone.cutout == .zero ? CGRect.null : orientation == "portrait"
                    ? CGRect(x: (size.width - phone.cutout.width) / 2, y: 0, width: phone.cutout.width, height: phone.cutout.height + 11)
                    : CGRect(x: 0, y: (size.height - phone.cutout.width) / 2, width: phone.cutout.height + 11, height: phone.cutout.width)
                for platform in GamePlatform.allCases {
                    let name = "\(phone.name) \(orientation) \(platform)"
                    let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: full)
                    let named: [(String, CGRect)] = [("dpad", l.dpad), ("a", l.a), ("b", l.b), ("x", l.x), ("y", l.y), ("ab", l.ab),
                                                     ("l", l.l), ("r", l.r), ("select", l.select), ("start", l.start),
                                                     ("menu", l.menu), ("home", l.home)].filter { !$0.1.isEmpty }
                    XCTAssertFalse(l.screen.intersects(cutout) && !full, "\(name): game under the cutout")
                    for (i, (first, a)) in named.enumerated() {
                        XCTAssertTrue(l.bounds.contains(a), "\(name): \(first) off the display")
                        XCTAssertFalse(a.intersects(cutout), "\(name): \(first) under the cutout")
                        XCTAssertLessThanOrEqual(a.maxY, size.height - insets.bottom + 0.5, "\(name): \(first) on the home indicator")
                        for (second, b) in named[(i + 1)...] {
                            let round = Set(["a", "b", "x", "y"])
                            if round.contains(first) && round.contains(second) { continue }
                            XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                        }
                    }
                    // The original's tilted speaker slots reach ~9 pt past their box: still on the display.
                    if !l.speaker.isEmpty {
                        XCTAssertTrue(l.bounds.insetBy(dx: 0, dy: 10).contains(l.speaker), "\(name): speaker off the edge")
                    }
                }
            }
        }
    }

    /// GBA on a phone on its side and full screen: L just above the d-pad and R just above
    /// A and B, the same small gap for both (upright they're tabs on the panel: below), clear of the screen, the cut-out and
    /// the home indicator. The foldables keep their own placement.
    func testGBAShouldersSitJustAboveTheControls() {
        for phone in Self.phones {
            let landscapeSize = CGSize(width: phone.size.height, height: phone.size.width)
            for (orientation, size, insets, full) in [("landscape", landscapeSize, phone.landscape, false),
                                                      ("full screen", landscapeSize, phone.landscape, true)] {
                let l = SkinLayout(size: size, insets: insets, platform: .gba, fullScreen: full)
                let name = "\(phone.name) \(orientation)"
                let lGap = l.dpad.minY - l.l.maxY, rGap = min(l.a.minY, l.b.minY) - l.r.maxY
                // Level and mirrored, the same size; the nearer one just above its controls.
                XCTAssertTrue((8...12).contains(min(lGap, rGap)), "\(name): L \(lGap), R \(rGap) pt above their controls")
                XCTAssertLessThanOrEqual(max(lGap, rGap), 40, "\(name): neither far from its controls")
                XCTAssertEqual(l.l.minY, l.r.minY, accuracy: 0.5, "\(name): level")
                XCTAssertEqual(l.l.width, l.r.width, accuracy: 0.5, "\(name): the same size")
                XCTAssertEqual(l.l.minX, size.width - l.r.maxX, accuracy: 0.5, "\(name): mirrored")
                for shoulder in [l.l, l.r] {
                    XCTAssertGreaterThanOrEqual(shoulder.minY, insets.top, "\(name): below the cut-out")
                    XCTAssertLessThanOrEqual(shoulder.maxY, size.height - insets.bottom, "\(name): above the home indicator")
                    XCTAssertGreaterThanOrEqual(shoulder.minX, 0); XCTAssertLessThanOrEqual(shoulder.maxX, size.width)
                    if !full { XCTAssertFalse(shoulder.intersects(l.bezel), "\(name): clear of the screen") }
                    for other in [l.dpad, l.a, l.b, l.ab, l.menu, l.home, l.select, l.start] where !other.isEmpty {
                        XCTAssertFalse(shoulder.intersects(other), "\(name): shoulder over another control")
                    }
                }
            }
        }
        // The folded foldable upright keeps L and R up under the screen.
        let folded = SkinLayout(size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                                platform: .gba)
        XCTAssertEqual(folded.l.minY, folded.r.minY, "foldable: L and R still level under the screen")
        XCTAssertGreaterThan(folded.dpad.minY - folded.l.maxY, 12, "foldable: not moved down")
    }

    // MARK: Phone portrait (single screen)

    /// A 393 x 852 phone upright: the game, panel, tabs and keys where the reference layout has them.
    func testPhonePortraitMatchesTheReferenceFractions() {
        let size = CGSize(width: 393, height: 852), insets = UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        let W = size.width, H = size.height, tol: CGFloat = 3
        func near(_ a: CGFloat, _ b: CGFloat, _ what: String, _ p: GamePlatform) {
            XCTAssertEqual(a, b, accuracy: tol, "\(p): \(what)")
        }
        for platform in [GamePlatform.gb, .gbc, .gba, .snes] {
            let l = SkinLayout(size: size, insets: insets, platform: platform)
            XCTAssertTrue(l.phonePortrait, "\(platform) uses the phone layout")
            near(l.screen.minX, 0, "screen edge to edge", platform)
            near(l.screen.width, W, "screen full width", platform)
            if platform == .gba {
                near(l.screen.minY, 0.149 * H, "screen top", platform)
                near(l.screen.maxY, 0.456 * H, "screen bottom", platform)
            } else {
                XCTAssertGreaterThanOrEqual(l.screen.minY, insets.top, "\(platform): below the Dynamic Island")
            }
            XCTAssertLessThan(l.screen.maxY, l.panelTop, "\(platform): screen above the panel")
            near(l.panelTop, 0.6075 * H, "panel edge", platform)
            near(l.notch.maxY, 0.625 * H, "notch floor", platform)
            near(l.notch.minX, 0.336 * W, "notch left", platform)
            near(l.notch.maxX, 0.664 * W, "notch right", platform)
            near(l.wordmark.midY, 0.611 * H, "wordmark", platform)
            near(l.dpad.midX, 0.246 * W, "d-pad x", platform); near(l.dpad.midY, 0.7835 * H, "d-pad y", platform)
            near(l.dpad.width, 0.406 * W, "d-pad size", platform)
            if platform == .snes {
                let keys = [l.a, l.b, l.x, l.y]
                let box = CGRect(x: 0.55 * W, y: 0.70 * H, width: 0.41 * W, height: 0.17 * H).insetBy(dx: -tol, dy: -tol)
                for k in keys {
                    XCTAssertTrue(box.contains(k), "SNES key \(k) in the A/B area")
                    near(k.width, 0.15 * W, "key size", platform)
                }
                for i in 0..<4 { for j in (i + 1)..<4 {
                    XCTAssertGreaterThanOrEqual(hypot(keys[i].midX - keys[j].midX, keys[i].midY - keys[j].midY), keys[i].width + 4, "SNES keys touch")
                } }
            } else {
                near(l.a.midX, 0.867 * W, "A x", platform); near(l.a.midY, 0.7515 * H, "A y", platform)
                near(l.b.midX, 0.650 * W, "B x", platform); near(l.b.midY, 0.8175 * H, "B y", platform)
                near(l.a.width, 0.18 * W, "A size", platform)
            }
            if platform.hasShoulders {
                near(l.l.minX, 0, "L left", platform); near(l.l.maxX, 0.336 * W, "L right", platform)
                near(l.l.minY, 0.6075 * H, "L top", platform); near(l.l.maxY, 0.6525 * H, "L bottom", platform)
                near(l.r.minX, 0.663 * W, "R left", platform); near(l.r.maxX, W, "R right", platform)
                near(l.r.minY, l.l.minY, "R level with L", platform)
            } else {
                XCTAssertTrue(l.l.isEmpty && l.r.isEmpty, "\(platform) has no tabs")
            }
            near(l.menu.midX, 0.078 * W, "Menu x", platform)
            near(l.select.midX, 0.416 * W, "Select x", platform)
            near(l.start.midX, 0.590 * W, "Start x", platform)
            for k in [l.menu, l.select, l.start] {
                near(k.midY, 0.9275 * H, "bottom row", platform)
                near(k.width, 0.06 * W, "small key", platform)
            }
            // Home on the skin too, beside Menu, in the same row and style.
            XCTAssertFalse(l.home.isEmpty, "\(platform): a Home key")
            near(l.home.midY, l.menu.midY, "Home in the row", platform)
            near(l.home.width, l.menu.width, "Home like Menu", platform)
            XCTAssertTrue(l.menu.maxX < l.home.minX && l.home.maxX < l.select.minX, "\(platform): Menu, Home, Select")
        }
    }

    /// Every regular phone upright, every single-screen console: nothing overlaps, it all
    /// stays clear of the cut-out and above the home indicator, the screen clear of the panel.
    func testPhonePortraitFitsEveryPhone() {
        for phone in Self.phones {
            for platform in [GamePlatform.gb, .gbc, .gba, .snes] {
                let l = SkinLayout(size: phone.size, insets: phone.portrait, platform: platform)
                let name = "\(phone.name) \(platform)"
                XCTAssertTrue(l.phonePortrait, name)
                XCTAssertGreaterThanOrEqual(l.screen.minY, phone.portrait.top, "\(name): screen below the cut-out")
                XCTAssertLessThanOrEqual(l.screen.maxY, l.wordmark.minY, "\(name): screen above the wordmark")
                let keys = [l.dpad, l.a, l.b, l.x, l.y, l.l, l.r, l.menu, l.home, l.select, l.start].filter { !$0.isEmpty }
                XCTAssertFalse(l.home.isEmpty, "\(name): a Home key")
                let round = [l.a, l.b, l.x, l.y].filter { !$0.isEmpty }
                for (i, k) in round.enumerated() {
                    for other in round[(i + 1)...] {
                        XCTAssertGreaterThanOrEqual(hypot(k.midX - other.midX, k.midY - other.midY), k.width + 4, "\(name): face keys touch")
                    }
                }
                for (i, k) in keys.enumerated() {
                    XCTAssertFalse(k.intersects(l.screen), "\(name): control over the game")
                    XCTAssertLessThanOrEqual(k.maxY, phone.size.height - phone.portrait.bottom, "\(name): above the home indicator")
                    XCTAssertGreaterThanOrEqual(k.minX, 0); XCTAssertLessThanOrEqual(k.maxX, phone.size.width)
                    for other in keys[(i + 1)...] where !(round.contains(k) && round.contains(other)) {
                        XCTAssertFalse(k.intersects(other), "\(name): \(k) overlaps \(other)")
                    }
                }
                // Labels under the bottom row stay on the display.
                XCTAssertLessThanOrEqual(l.menuLabel.maxY, phone.size.height - 2, "\(name): labels on the display")
            }
            // The DS and 3DS keep their own skins.
            XCTAssertFalse(SkinLayout(size: phone.size, insets: phone.portrait, platform: .nds).phonePortrait)
        }
        // The folded foldable upright keeps its own layout.
        XCTAssertFalse(SkinLayout(size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                                  platform: .gba).phonePortrait)
    }

    /// Every skin, on every console, display shape and orientation (full screen too), has its
    /// own Menu key and its own Home key: both on the display, apart from each other and
    /// from every other control.
    func testEverySkinHasMenuAndHome() {
        var shapes: [(String, CGSize, UIEdgeInsets)] = []
        for phone in Self.phones {
            shapes.append(("\(phone.name) portrait", phone.size, phone.portrait))
            shapes.append(("\(phone.name) landscape", CGSize(width: phone.size.height, height: phone.size.width), phone.landscape))
        }
        shapes += [("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
                   ("closed landscape", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)),
                   ("open portrait", CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
                   ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20))]
        for (name, size, insets) in shapes {
            for platform in GamePlatform.allCases {
                for full in [false, true] {
                    let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: full)
                    let what = "\(name) \(platform)\(full ? " full screen" : "")"
                    XCTAssertFalse(l.menu.isEmpty, "\(what): no Menu key")
                    XCTAssertFalse(l.home.isEmpty, "\(what): no Home key")
                    XCTAssertTrue(l.bounds.contains(l.menu) && l.bounds.contains(l.home), "\(what): Menu or Home off the display")
                    XCTAssertFalse(l.menu.intersects(l.home), "\(what): Menu and Home overlap")
                    for other in [l.dpad, l.a, l.b, l.x, l.y, l.l, l.r, l.select, l.start, l.ab, l.circlePad] where !other.isEmpty {
                        XCTAssertFalse(other.intersects(l.menu) || other.intersects(l.home), "\(what): Menu or Home over a control")
                    }
                }
            }
            let bare = SkinLayout.controllerOnly(size: size, insets: insets, platform: .gba)
            XCTAssertFalse(bare.menu.isEmpty || bare.home.isEmpty || bare.menu.intersects(bare.home), "\(name) controller: Menu and Home")
        }
    }

    static let duoShapes: [(String, CGSize, UIEdgeInsets)] = [
        ("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
        ("open portrait", CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
    ]

    /// Upright on the foldable: Menu, Home, Select and Start all one size, a size bigger
    /// than before, Menu and Home mirroring Select and Start about the middle.
    func testDuoPortraitKeysEqualAndMirrored() {
        for (name, size, insets) in Self.duoShapes {
            let mid = size.width / 2
            for platform in GamePlatform.allCases {
                let l = SkinLayout(size: size, insets: insets, platform: platform)
                let what = "\(name) \(platform)"
                let keys = [l.menu, l.home, l.select, l.start]
                for k in keys {
                    XCTAssertEqual(k.width, l.menu.width, accuracy: 0.5, "\(what): keys one size")
                    XCTAssertEqual(k.height, l.menu.height, accuracy: 0.5, "\(what): keys one size")
                }
                if platform == .nds || platform == .n3ds {
                    // One row under the touch screen: Menu ↔ Start, Home ↔ Select.
                    XCTAssertGreaterThanOrEqual(l.menu.minY, l.lowerScreen.maxY + 5, "\(what): row under the touch screen")
                    for k in keys { XCTAssertEqual(k.midY, l.menu.midY, accuracy: 0.5, "\(what): one row") }
                    XCTAssertEqual((l.menu.midX + l.start.midX) / 2, mid, accuracy: 0.5, "\(what): Menu mirrors Start")
                    XCTAssertEqual((l.home.midX + l.select.midX) / 2, mid, accuracy: 0.5, "\(what): Home mirrors Select")
                    XCTAssertGreaterThanOrEqual(l.menu.width, 18, "\(what): a size bigger")
                    for label in l.keyLabels where ["MENU", "HOME", "SELECT", "START"].contains(label.text) {
                        let key = [l.menu, l.home, l.select, l.start][["MENU", "HOME", "SELECT", "START"].firstIndex(of: label.text)!]
                        XCTAssertEqual(label.frame.midX, key.midX, accuracy: 0.5, "\(what): \(label.text) centred under its key")
                    }
                } else {
                    // Menu over Select, Home over Start, the pairs centred.
                    XCTAssertEqual(l.menu.midX, l.select.midX, accuracy: 0.5, "\(what): Menu over Select")
                    XCTAssertEqual(l.home.midX, l.start.midX, accuracy: 0.5, "\(what): Home over Start")
                    XCTAssertEqual((l.menu.midX + l.home.midX) / 2, mid, accuracy: 0.5, "\(what): centred")
                    XCTAssertEqual(l.menu.midY, l.home.midY, accuracy: 0.5, what)
                    XCTAssertEqual(l.select.midY, l.start.midY, accuracy: 0.5, what)
                    XCTAssertGreaterThanOrEqual(l.menu.width, 52 * 1.15, "\(what): a size bigger")
                }
            }
        }
    }

    /// Wherever the 3DS's circle pad and d-pad appear together: the same size, one directly
    /// over the other or beside it on the same line, apart, on the display, clear of the rest.
    func testCirclePadAndDpadMatch() {
        var shapes = Self.duoShapes + [("closed landscape", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)),
                                       ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20))]
        for phone in Self.phones {
            shapes.append(("\(phone.name) portrait", phone.size, phone.portrait))
            shapes.append(("\(phone.name) landscape", CGSize(width: phone.size.height, height: phone.size.width), phone.landscape))
        }
        for (name, size, insets) in shapes {
            let l = SkinLayout(size: size, insets: insets, platform: .n3ds)
            guard !l.circlePad.isEmpty else { continue }
            let (pad, dpad) = (l.circlePad, l.dpad)
            XCTAssertEqual(pad.width, dpad.width, accuracy: 1, "\(name): circle pad and d-pad one size")
            let stacked = abs(pad.midX - dpad.midX) < 1, beside = abs(pad.midY - dpad.midY) < 1
            XCTAssertTrue(stacked || beside, "\(name): circle pad over or beside the d-pad, in line")
            if stacked { XCTAssertLessThan(pad.maxY, dpad.minY, "\(name): circle pad above the d-pad") }
            XCTAssertFalse(pad.intersects(dpad), name)
            for part in [pad, dpad] {
                XCTAssertTrue(l.bounds.contains(part), "\(name): on the display")
                for other in [l.upperScreen, l.lowerScreen, l.a, l.b, l.x, l.y, l.l, l.r, l.menu, l.home, l.start, l.select]
                    + l.keyLabels.map(\.frame) where !other.isEmpty {
                    XCTAssertFalse(part.intersects(other), "\(name): circle pad or d-pad over something")
                }
            }
        }
    }
}
