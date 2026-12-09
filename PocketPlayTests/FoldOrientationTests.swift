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

    /// The cover screen as iOS lays it out each way the shut phone can be held. The camera
    /// hole (reported as a side inset) is at the outer edge, across from the hinge.
    static let shutLandscapeHingeTop = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84))
    static let shutLandscapeHingeBottom = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))
    static let shutUprightHingeRight = (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))
    static let shutUprightHingeLeft = (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 21, right: 84))

    /// The closed DS case puts its hinge bar (with the power and charge lights) on the edge
    /// across from the camera hole, where the phone's hinge is, however the shut phone is held.
    func testClosedCaseHingeIsAcrossFromTheCamera() {
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutLandscapeHingeTop.0, insets: Self.shutLandscapeHingeTop.1), .top)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutLandscapeHingeBottom.0, insets: Self.shutLandscapeHingeBottom.1), .bottom)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutUprightHingeRight.0, insets: Self.shutUprightHingeRight.1), .right)
        XCTAssertEqual(ClosedLidLayout.hingeEdge(size: Self.shutUprightHingeLeft.0, insets: Self.shutUprightHingeLeft.1), .left)
        // Folded from open upright and held normally: camera at the top-left corner, so the
        // hinge is along the bottom, with the lights on that bar.
        let (size, insets) = Self.shutLandscapeHingeBottom
        let lid = ClosedLidLayout(size: size, insets: insets)
        XCTAssertEqual(lid.edge, .bottom)
        XCTAssertGreaterThan(lid.onScreen(lid.hinge, size: size).midY, size.height / 2, "hinge bar along the bottom")
        XCTAssertGreaterThan(lid.onScreen(lid.powerLight, size: size).midY, size.height / 2, "lights on the hinge bar")
        let camera = SkinLayout.coverCamera(size: size, insets: insets)!
        XCTAssertLessThan(camera.midY, size.height / 2, "camera at the other edge")
    }

    /// Unfolding with the phone upright (or flat) holds the game upright, whatever the cover
    /// screen was; unfolding while holding it sideways, or any other change, doesn't.
    func testOpeningUprightHoldsUpright() {
        for device: UIDeviceOrientation in [.portrait, .portraitUpsideDown, .faceUp, .faceDown, .unknown] {
            XCTAssertTrue(FoldOrientation.holdsUpright(arriving: .open, from: .closed, device: device), "\(device.rawValue)")
        }
        for device: UIDeviceOrientation in [.landscapeLeft, .landscapeRight] {
            XCTAssertFalse(FoldOrientation.holdsUpright(arriving: .open, from: .closed, device: device), "sideways on purpose")
        }
        XCTAssertFalse(FoldOrientation.holdsUpright(arriving: .closed, from: .open, device: .portrait), "shutting holds nothing")
        XCTAssertFalse(FoldOrientation.holdsUpright(arriving: .open, from: .open, device: .portrait), "turning while open")
        XCTAssertFalse(FoldOrientation.holdsUpright(arriving: .other, from: .other, device: .portrait), "regular iPhone")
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

    /// Open, upright, but iOS left the interface sideways: the game turns itself upright.
    func testOpenUprightButSidewaysInterfaceTurnsTheGame() {
        typealias F = FoldOrientation
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .landscapeRight, device: .portrait, holding: false), -90)
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .landscapeLeft, device: .portrait, holding: false), 90)
        // Lying flat just after opening: only while held upright.
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .landscapeLeft, device: .faceUp, holding: true), 90)
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .landscapeLeft, device: .faceUp, holding: false), 0)
        // Held sideways, or iOS already upright, or not the open foldable: nothing to do.
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .landscapeLeft, device: .landscapeRight, holding: true), 0)
        XCTAssertEqual(F.counterTurn(posture: .open, interface: .portrait, device: .portrait, holding: true), 0)
        XCTAssertEqual(F.counterTurn(posture: .other, interface: .landscapeLeft, device: .portrait, holding: false), 0)
        XCTAssertEqual(F.counterTurn(posture: .closed, interface: .landscapeLeft, device: .portrait, holding: false), 0)
    }

    /// The safe area turns with the game, so the camera side stays clear.
    func testTurnedInsets() {
        let i = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        XCTAssertEqual(FoldOrientation.turned(i, by: 0), i)
        XCTAssertEqual(FoldOrientation.turned(i, by: -90), UIEdgeInsets(top: 2, left: 3, bottom: 4, right: 1))
        XCTAssertEqual(FoldOrientation.turned(i, by: 90), UIEdgeInsets(top: 4, left: 1, bottom: 2, right: 3))
    }
}
