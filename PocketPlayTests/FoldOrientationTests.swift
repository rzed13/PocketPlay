// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// On the foldable a game's way up follows the fold: shut, sideways with the hinge on top;
/// opened, upright. Never what the other screen had.
@MainActor
final class FoldOrientationTests: XCTestCase {
    /// The screens as each orientation lays them out (size, then safe area).
    static let openUpright = (CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0))
    static let openSideways = (CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20))
    /// Shut, landscape-right: the hinge along the top, the camera hole top-left.
    static let shutHingeOnTop = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))

    static func screen(for orientation: UIInterfaceOrientationMask, open: Bool) -> (CGSize, UIEdgeInsets)? {
        switch (orientation, open) {
        case (.portrait, true): return openUpright
        case (.landscapeRight, false): return shutHingeOnTop
        default: return nil
        }
    }

    func testPostureFromTheScreen() {
        XCTAssertEqual(FoldOrientation.posture(screen: CGSize(width: 466, height: 678)), .closed)
        XCTAssertEqual(FoldOrientation.posture(screen: CGSize(width: 678, height: 466)), .closed)
        XCTAssertEqual(FoldOrientation.posture(screen: CGSize(width: 669, height: 951)), .open)
        XCTAssertEqual(FoldOrientation.posture(screen: CGSize(width: 951, height: 669)), .open)
        for phone in [CGSize(width: 402, height: 874), CGSize(width: 440, height: 956), CGSize(width: 375, height: 667),
                      CGSize(width: 874, height: 402), CGSize(width: 820, height: 1180), CGSize(width: 1024, height: 1366)] {
            XCTAssertEqual(FoldOrientation.posture(screen: phone), .other, "\(phone): not the foldable")
            XCTAssertEqual(FoldOrientation.allowed(.other), .allButUpsideDown)
        }
    }

    func testShutIsAlwaysSidewaysHingeOnTopAndOpenStartsUpright() {
        XCTAssertEqual(FoldOrientation.allowed(.closed), .landscapeRight, "shut: never turns")
        XCTAssertEqual(FoldOrientation.arriving(.closed), .landscapeRight)
        XCTAssertEqual(FoldOrientation.arriving(.open), .portrait, "opened: upright, as the inside screen is held")
        XCTAssertEqual(FoldOrientation.allowed(.open), .allButUpsideDown, "open: turns freely after that")
        XCTAssertNil(FoldOrientation.arriving(.other))
        // Landscape-right puts the camera hole top-left, so the case's hinge is on top.
        let (size, insets) = Self.shutHingeOnTop
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: size, insets: insets), .top)
    }

    /// Open (upright or sideways), shut, open again, with every console: shut, the skin is
    /// sideways the right way up (and a DS or 3DS sleeps under the case, hinge on top);
    /// opened again, the game is upright, not left sideways.
    func testOpenShutOpenWithEveryConsole() {
        for start in [Self.openUpright, Self.openSideways] {
            for platform in GamePlatform.allCases {
                let name = "\(platform) from \(start.0)"
                var layout = SkinLayout(size: start.0, insets: start.1, platform: platform)
                XCTAssertFalse(layout.screen.isEmpty, name)

                // Shut.
                guard let target = FoldOrientation.arriving(FoldOrientation.posture(screen: CGSize(width: 466, height: 678))),
                      let (shut, shutInsets) = Self.screen(for: target, open: false) else { return XCTFail(name) }
                layout = SkinLayout(size: shut, insets: shutInsets, platform: platform)
                XCTAssertEqual(layout.mode, .landscape, "\(name): shut, sideways")
                XCTAssertNotNil(SkinLayout.coverCamera(size: shut, insets: shutInsets), "\(name): on the cover screen")
                XCTAssertGreaterThan(layout.screen.width, 0, name)
                let sleeps = DuoLid.sleeps(platform: platform, size: shut, insets: shutInsets, pauses: true)
                XCTAssertEqual(sleeps, platform == .nds || platform == .n3ds, "\(name): two-screen games sleep")
                if sleeps { XCTAssertEqual(ClosedLidLayout(size: shut, insets: shutInsets).edge, .top, "\(name): hinge on top") }

                // Open again.
                guard let back = FoldOrientation.arriving(FoldOrientation.posture(screen: CGSize(width: 669, height: 951))),
                      let (open, openInsets) = Self.screen(for: back, open: true) else { return XCTFail(name) }
                layout = SkinLayout(size: open, insets: openInsets, platform: platform)
                XCTAssertNotEqual(layout.mode, .landscape, "\(name): open again, upright")
                XCTAssertFalse(DuoLid.sleeps(platform: platform, size: open, insets: openInsets, pauses: true), name)
            }
        }
    }
}
