// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// On a regular iPhone held sideways, Full-Screen and controller mode give the game the
/// display's whole height at its own shape, centred, clear of the island or notch.
@MainActor
final class FullScreenFillTests: XCTestCase {
    /// Sideways screens and safe areas, as iOS reports them.
    static let phones: [(String, CGSize, UIEdgeInsets)] = [
        ("iPhone 17", CGSize(width: 874, height: 402), UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 62)),
        ("iPhone 18 Pro Max", CGSize(width: 956, height: 440), UIEdgeInsets(top: 0, left: 62, bottom: 20, right: 62)),
        ("iPhone 17e", CGSize(width: 844, height: 390), UIEdgeInsets(top: 0, left: 47, bottom: 21, right: 47)),
        ("iPhone SE", CGSize(width: 667, height: 375), .zero),
        ("iPhone 13 mini", CGSize(width: 812, height: 375), UIEdgeInsets(top: 0, left: 50, bottom: 21, right: 50)),
    ]

    func testEveryConsoleFillsTheHeight() {
        var report: [String] = []
        for (name, size, insets) in Self.phones {
            for platform in GamePlatform.allCases {
                for (modeName, layout) in [("full screen", SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true)),
                                           ("controller", SkinLayout.controllerOnly(size: size, insets: insets, platform: platform))] {
                    let rect = layout.screen
                    let label = "\(name) \(platform) \(modeName)"
                    report.append("\(label): \(Int(rect.minX.rounded())),\(Int(rect.minY.rounded())) \(Int(rect.width.rounded()))x\(Int(rect.height.rounded()))")
                    XCTAssertEqual(rect.midX, size.width / 2, accuracy: 1, "\(label): centred")
                    XCTAssertGreaterThanOrEqual(rect.minX, max(insets.left, insets.right) - 0.5, "\(label): clear of the island")
                    XCTAssertLessThanOrEqual(rect.maxX, size.width - max(insets.left, insets.right) + 0.5, label)
                    // As tall as the display unless the room's width stops it first.
                    let room = size.width - 2 * max(insets.left, insets.right)
                    let widthBound = rect.width >= room - 1
                    if !widthBound { XCTAssertEqual(rect.height, size.height, accuracy: 0.5, "\(label): full height") }
                    // The picture in that window is the largest fit (no shrinking or snapping).
                    let shown = CGSize(width: 160, height: 160 / max(rect.width / max(rect.height, 1), 0.01))
                    XCTAssertEqual(ScreenFit().frame(for: shown, in: rect).height, rect.height, accuracy: 0.5, label)
                }
            }
        }
        print(report.joined(separator: "\n"))
    }

    func testStretchFillsTheRoomButNotSkinsOrTouchScreens() {
        for (name, size, insets) in Self.phones {
            let room = SkinLayout.gameRoom(size: size, insets: insets)
            for platform in GamePlatform.allCases where !platform.hasTouchScreen {
                let full = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true, stretch: true)
                XCTAssertEqual(full.screen, room, "\(name) \(platform) full screen")
                XCTAssertTrue(full.stretched)
                let bare = SkinLayout.controllerOnly(size: size, insets: insets, platform: platform, stretch: true)
                XCTAssertEqual(bare.screen, room, "\(name) \(platform) controller")
                XCTAssertTrue(bare.stretched)
                let skinned = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: false, stretch: true)
                XCTAssertFalse(skinned.stretched, "\(name) \(platform): skins keep the shape")
            }
            for platform in [GamePlatform.nds, .n3ds] {
                XCTAssertFalse(SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true, stretch: true).stretched)
                XCTAssertFalse(SkinLayout.controllerOnly(size: size, insets: insets, platform: platform, stretch: true).stretched)
            }
        }
    }

    func testDSScreensSideBySide() {
        for (name, size, insets) in Self.phones {
            for platform in [GamePlatform.nds, .n3ds] {
                let stacked = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true)
                let side = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true, dsScreens: .sideBySide)
                let label = "\(name) \(platform)"
                XCTAssertTrue(stacked.lowerScreen.isEmpty, "\(label): stacked by default")
                XCTAssertFalse(side.lowerScreen.isEmpty, label)
                // Touch screen on the left, top screen on the right, level and centred.
                XCTAssertLessThan(side.lowerScreen.maxX, side.upperScreen.minX, label)
                XCTAssertEqual(side.lowerScreen.minY, side.upperScreen.minY, accuracy: 0.5, label)
                XCTAssertEqual(side.screen.midX, size.width / 2, accuracy: 1, label)
                XCTAssertEqual(side.lowerScreen.width / side.lowerScreen.height, 4.0 / 3.0, accuracy: 0.01, label)
                // Bigger than stacked.
                let area = { (r: CGRect) in r.width * r.height }
                XCTAssertGreaterThan(area(side.lowerScreen), area(stacked.touchScreen) * 1.2, label)
                // The touch screen maps to its own pixels; the d-pad sits at its left edge at most.
                XCTAssertEqual(side.touchScreen, side.lowerScreen, label)
                let corner = side.touchScreenPixel(at: CGPoint(x: side.lowerScreen.maxX - 0.5, y: side.lowerScreen.maxY - 0.5))
                XCTAssertEqual(corner?.x, Int(side.touchPixels.width) - 1, label)
                XCTAssertEqual(corner?.y, Int(side.touchPixels.height) - 1, label)
                XCTAssertLessThan(side.dpad.midX, side.lowerScreen.midX, "\(label): d-pad only over the touch screen's edge")
                let keys = [side.a, side.b, side.x, side.y].reduce(CGRect.null) { $0.union($1) }
                XCTAssertGreaterThan(keys.midX, side.lowerScreen.maxX, "\(label): A/B/X/Y over the top screen side")
                XCTAssertEqual(side.screenParts.count, 2, label)
            }
        }
    }
}
