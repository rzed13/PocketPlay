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
}
