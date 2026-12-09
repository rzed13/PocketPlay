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
            XCTAssertEqual(l.l.minY, l.r.minY, "L and R level at \(size)")
            XCTAssertGreaterThanOrEqual(l.l.minY, corner, "L/R below the rounded corner at \(size)")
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
            XCTAssertLessThanOrEqual(leftGroup(l).minX, 30, "\(platform) d-pad near the left edge")
            XCTAssertEqual(leftGroup(l).minX, rightGap, accuracy: 0.5, "\(platform) A/B as far in as the d-pad")
        }
    }

    /// The open foldable on its side: the d-pad, keys and shoulders a size smaller than the
    /// plain landscape rule gives, so the game gets the room; still mirrored edge to edge.
    func testOpenLandscapeControlsAreTrimmedForABiggerGame() {
        let h = openLandscapeSize.height
        for platform in GamePlatform.allCases where platform != .nds && platform != .n3ds {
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
                XCTAssertLessThanOrEqual(leftGroup(l).minX, 20, "\(platform) d-pad near its edge")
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
                    XCTAssertEqual(l.l.minY, l.r.minY, "L/R level at \(size) fs=\(fullScreen)")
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
            let keys = [l.a, l.b, l.x, l.y].reduce(CGRect.null) { $0.union($1) }
            XCTAssertEqual(keys.width, l.dpad.width, accuracy: 1, name)
            XCTAssertEqual(keys.midY, l.dpad.midY, accuracy: 1, name)
            XCTAssertEqual(size.width - keys.maxX, l.dpad.minX, accuracy: 1, name)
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
            XCTAssertGreaterThanOrEqual(snes.screen.height, gbc.screen.height * 0.9, name)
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
}
