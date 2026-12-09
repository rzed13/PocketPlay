// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// On the foldable a game follows how the phone is held, open or shut; only the closed DS
/// case is always sideways, with its hinge on the phone's hinge side.
@MainActor
final class FoldOrientationTests: XCTestCase {
    /// The screens as each orientation lays them out (size, then safe area).
    static let openUpright = (CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0))
    static let openSideways = (CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20))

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

    func testNothingIsForcedByTheFold() {
        for posture in [FoldOrientation.Posture.closed, .open, .other] {
            XCTAssertEqual(FoldOrientation.allowed(posture), .allButUpsideDown, "\(posture): follows how the phone is held")
        }
    }

    /// The cover screen as iOS lays it out each way the shut phone can be held.
    static let shutLandscapeHingeTop = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))
    static let shutLandscapeHingeBottom = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84))
    static let shutUprightHingeRight = (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84))
    static let shutUprightHingeLeft = (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))

    /// The closed DS case puts its hinge on the side where the camera hole (and the phone's
    /// hinge) really is, whichever way up the shut phone is held, so it is never upside down.
    func testClosedCaseHingeFollowsTheRealHinge() {
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutLandscapeHingeTop.0, insets: Self.shutLandscapeHingeTop.1), .top)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutLandscapeHingeBottom.0, insets: Self.shutLandscapeHingeBottom.1), .bottom)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutUprightHingeRight.0, insets: Self.shutUprightHingeRight.1), .right)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutUprightHingeLeft.0, insets: Self.shutUprightHingeLeft.1), .left)
        // Folded from open upright: the shut phone sits landscape, hinge on top.
        let (size, insets) = Self.shutLandscapeHingeTop
        let lid = ClosedLidLayout(size: size, insets: insets)
        XCTAssertEqual(lid.edge, .top)
        XCTAssertLessThan(lid.onScreen(lid.hinge, size: size).midY, size.height / 2, "hinge bar drawn along the top")
    }

    /// Every console, every start (open upright or sideways), shut held each way, then
    /// opened again each way: the skin is laid out from the screen it lands on, so it is
    /// upright when held upright and sideways only when held sideways.
    func testOpenShutTurnOpenWithEveryConsole() {
        let opens = [("open upright", Self.openUpright, false), ("open sideways", Self.openSideways, true)]
        let shuts = [("shut landscape", Self.shutLandscapeHingeTop, true), ("shut landscape flipped", Self.shutLandscapeHingeBottom, true),
                     ("shut upright", Self.shutUprightHingeRight, false), ("shut upright flipped", Self.shutUprightHingeLeft, false)]
        for platform in GamePlatform.allCases {
            for (startName, start, _) in opens {
                XCTAssertFalse(SkinLayout(size: start.0, insets: start.1, platform: platform).screen.isEmpty, "\(platform) \(startName)")
                for (shutName, shut, shutSideways) in shuts {
                    let name = "\(platform) \(startName) → \(shutName)"
                    let layout = SkinLayout(size: shut.0, insets: shut.1, platform: platform)
                    XCTAssertGreaterThan(layout.screen.width, 0, name)
                    if shutSideways { XCTAssertEqual(layout.mode, .landscape, name) } else { XCTAssertNotEqual(layout.mode, .landscape, name) }
                    let sleeps = DuoLid.sleeps(platform: platform, size: shut.0, insets: shut.1, pauses: true)
                    XCTAssertEqual(sleeps, platform == .nds || platform == .n3ds, "\(name): two-screen games sleep")
                    XCTAssertFalse(DuoLid.sleeps(platform: platform, size: shut.0, insets: shut.1, pauses: false), "\(name): setting off")
                    for (backName, back, backSideways) in opens {
                        let reopened = SkinLayout(size: back.0, insets: back.1, platform: platform)
                        if backSideways { XCTAssertEqual(reopened.mode, .landscape, "\(name) → \(backName)") }
                        else { XCTAssertNotEqual(reopened.mode, .landscape, "\(name) → \(backName)") }
                        XCTAssertFalse(DuoLid.sleeps(platform: platform, size: back.0, insets: back.1, pauses: true), "\(name) → \(backName)")
                    }
                }
            }
        }
    }
}
