// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// With a controller connected, and in Full-Screen Landscape, the game is as large as the
/// whole display allows at its own shape, centred, for every console on every device and
/// either way up. Only a real cut-out (an iPhone's island or notch, kept clear on both
/// sides so the game stays centred) takes room from it; the foldable's camera hole, its
/// status bar strip and the home indicator don't.
final class FullScreenFitTests: XCTestCase {
    struct Display {
        let name: String
        let size: CGSize
        let insets: UIEdgeInsets
        /// Points kept clear across (left and right) and down (top and bottom).
        let clear: (across: CGFloat, down: CGFloat)
    }

    static let displays: [Display] = [
        Display(name: "iPhone upright", size: CGSize(width: 402, height: 874),
                insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), clear: (0, 62)),
        Display(name: "iPhone sideways", size: CGSize(width: 874, height: 402),
                insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), clear: (62, 0)),
        Display(name: "iPhone sideways, notch one side", size: CGSize(width: 874, height: 402),
                insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 0), clear: (62, 0)),
        Display(name: "big iPhone upright", size: CGSize(width: 440, height: 956),
                insets: UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0), clear: (0, 62)),
        Display(name: "big iPhone sideways", size: CGSize(width: 956, height: 440),
                insets: UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62), clear: (62, 0)),
        Display(name: "home-button iPhone upright", size: CGSize(width: 375, height: 667), insets: .zero, clear: (0, 0)),
        Display(name: "home-button iPhone sideways", size: CGSize(width: 667, height: 375), insets: .zero, clear: (0, 0)),
        Display(name: "folded upright", size: CGSize(width: 466, height: 678),
                insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), clear: (0, 0)),
        Display(name: "folded sideways, camera left", size: CGSize(width: 678, height: 466),
                insets: UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0), clear: (0, 0)),
        Display(name: "folded sideways, camera right", size: CGSize(width: 678, height: 466),
                insets: UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84), clear: (0, 0)),
        Display(name: "open upright", size: CGSize(width: 669, height: 951),
                insets: UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0), clear: (0, 0)),
        Display(name: "open upright, side inset", size: CGSize(width: 669, height: 951),
                insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), clear: (0, 0)),
        Display(name: "open sideways", size: CGSize(width: 951, height: 669),
                insets: UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20), clear: (0, 0)),
        Display(name: "open sideways, side inset", size: CGSize(width: 951, height: 669),
                insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84), clear: (0, 0)),
    ]

    /// The room the game may use on `display`.
    static func room(_ display: Display) -> CGRect {
        CGRect(origin: .zero, size: display.size).insetBy(dx: display.clear.across, dy: display.clear.down)
    }

    /// The largest game (both screens and the gap between them, for the DS and 3DS) that fits `room`.
    static func expected(_ platform: GamePlatform, room: CGRect, controllerOnly: Bool, sideways: Bool, sideBySide: Bool = false) -> CGRect {
        guard platform.hasTouchScreen else { return SkinLayout.fit(DisplaySettings.aspect(for: platform), in: room) }
        let top = SkinLayout.topScreenAspect(threeDS: platform == .n3ds), lower: CGFloat = 4.0 / 3.0
        let gap = SkinLayout.controllerOnlyScreenGap
        let size: CGSize
        if (controllerOnly || sideBySide) && sideways {
            let s = min(room.height, (room.width - gap) / (top + lower))
            size = CGSize(width: s * (top + lower) + gap, height: s)
        } else if controllerOnly {
            let s = min((room.height - gap) / 2, room.width / top)
            size = CGSize(width: s * top, height: 2 * s + gap)
        } else {
            return SkinLayout.fit(platform.screenAspect, in: room)
        }
        return CGRect(x: room.midX - size.width / 2, y: room.midY - size.height / 2, width: size.width, height: size.height)
    }

    func check(_ layout: SkinLayout, _ expected: CGRect, _ display: Display, _ what: String) {
        let game = layout.screen
        let name = "\(what) on \(display.name)"
        XCTAssertEqual(game.width, expected.width, accuracy: 1, "\(name): as wide as fits")
        XCTAssertEqual(game.height, expected.height, accuracy: 1, "\(name): as tall as fits")
        XCTAssertEqual(game.midX, display.size.width / 2, accuracy: 1, "\(name): centred across")
        XCTAssertEqual(game.midY, display.size.height / 2, accuracy: 1, "\(name): centred down")
        XCTAssertTrue(CGRect(origin: .zero, size: display.size).insetBy(dx: -0.5, dy: -0.5).contains(game), "\(name): on screen")
    }

    func testControllerConnectedGameFillsTheDisplay() {
        for display in Self.displays {
            for platform in GamePlatform.allCases {
                let layout = SkinLayout.controllerOnly(size: display.size, insets: display.insets, platform: platform)
                let sideways = display.size.width > display.size.height
                check(layout, Self.expected(platform, room: Self.room(display), controllerOnly: true, sideways: sideways),
                      display, "\(platform) with a controller")
            }
        }
    }

    func testFullScreenLandscapeGameFillsTheDisplay() {
        for display in Self.displays where display.size.width > display.size.height {
            for platform in GamePlatform.allCases {
                let layout = SkinLayout(size: display.size, insets: display.insets, platform: platform, fullScreen: true)
                // Wide phones put the DS and 3DS screens side by side; the foldable keeps them stacked.
                let wide = display.size.height / display.size.width < 0.6
                check(layout, Self.expected(platform, room: Self.room(display), controllerOnly: false, sideways: true, sideBySide: wide),
                      display, "\(platform) full screen")
            }
        }
    }
}
