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

    // Dennis's sequence: open upright, playing; fold top-down (the cover screen now read
    // sideways); unfold still held that way. iOS carries the sideways reading over; the
    // game comes back upright as before the fold, and later real turns follow the phone.
    let openUp = FoldOrientation.Posture.open, shut = FoldOrientation.Posture.closed

    func testUnfoldGivesBackUprightFromBeforeTheFold() {
        var m = FoldMemory()
        XCTAssertNil(m.observe(posture: openUp, interface: .portrait, at: 0))
        XCTAssertEqual(m.turn(for: .portrait), 0, "playing upright: nothing turned")
        // Folded: the cover screen read sideways, which never touches the open screen's memory.
        XCTAssertNil(m.observe(posture: shut, interface: .landscapeRight, at: 10))
        XCTAssertNil(m.observe(posture: shut, interface: .landscapeLeft, at: 11))
        XCTAssertEqual(m.openOrientation, .portrait)
        // Unfolded still held that way: iOS shows landscape; portrait is asked for, once.
        XCTAssertEqual(m.observe(posture: openUp, interface: .landscapeRight, at: 20), .portrait)
        XCTAssertNil(m.observe(posture: openUp, interface: .landscapeRight, at: 20.3), "asked once")
        XCTAssertEqual(m.turn(for: .landscapeRight), -90, "game turned back to upright")
        XCTAssertEqual(m.turn(for: .landscapeLeft), 90)
        // Phone readings during the unfold itself are ignored.
        m.deviceTurned(to: .landscapeLeft, at: 20.5)
        XCTAssertEqual(m.turn(for: .landscapeRight), -90)
        XCTAssertNil(m.observe(posture: openUp, interface: .landscapeRight, at: 22), "still upright after settling")
        XCTAssertEqual(m.turn(for: .landscapeRight), -90)
        // A real turn sideways afterwards: iOS is in charge again, nothing turned.
        m.deviceTurned(to: .landscapeRight, at: 30)
        XCTAssertEqual(m.turn(for: .landscapeRight), 0)
        XCTAssertNil(m.observe(posture: openUp, interface: .landscapeLeft, at: 31))
        XCTAssertEqual(m.openOrientation, .landscapeLeft)
    }

    func testUnfoldGivesBackSidewaysFromBeforeTheFold() {
        var m = FoldMemory()
        _ = m.observe(posture: openUp, interface: .landscapeLeft, at: 0)
        _ = m.observe(posture: shut, interface: .portrait, at: 5)
        XCTAssertEqual(m.observe(posture: openUp, interface: .portrait, at: 9), .landscapeLeft)
        XCTAssertEqual(m.turn(for: .portrait), -90)
        // iOS does turn it: nothing for the game to do, and the memory follows from there.
        _ = m.observe(posture: openUp, interface: .landscapeLeft, at: 9.4)
        XCTAssertEqual(m.turn(for: .landscapeLeft), 0)
        _ = m.observe(posture: openUp, interface: .landscapeLeft, at: 12)
        XCTAssertNil(m.restoring)
        _ = m.observe(posture: openUp, interface: .portrait, at: 20)
        XCTAssertEqual(m.openOrientation, .portrait, "turned upright on purpose later")
    }

    func testUnfoldWithIOSAlreadyRightAndRegularPhones() {
        var m = FoldMemory()
        _ = m.observe(posture: openUp, interface: .portrait, at: 0)
        _ = m.observe(posture: shut, interface: .portrait, at: 1)
        XCTAssertEqual(m.observe(posture: openUp, interface: .portrait, at: 2), .portrait)
        XCTAssertEqual(m.turn(for: .portrait), 0)
        _ = m.observe(posture: openUp, interface: .portrait, at: 4)
        XCTAssertNil(m.restoring)
        // A regular iPhone never folds: nothing is ever asked for or turned.
        var phone = FoldMemory()
        for (t, o) in [(0.0, UIInterfaceOrientation.portrait), (1, .landscapeLeft), (2, .landscapeRight)] {
            XCTAssertNil(phone.observe(posture: .other, interface: o, at: t))
            XCTAssertEqual(phone.turn(for: o), 0)
        }
    }

    /// The turned game's safe area: the camera side stays clear.
    func testTurnedInsets() {
        let i = UIEdgeInsets(top: 1, left: 2, bottom: 3, right: 4)
        XCTAssertEqual(FoldMemory.turned(i, by: 0), i)
        XCTAssertEqual(FoldMemory.turned(i, by: -90), UIEdgeInsets(top: 2, left: 3, bottom: 4, right: 1))
        XCTAssertEqual(FoldMemory.turned(i, by: 90), UIEdgeInsets(top: 4, left: 1, bottom: 2, right: 3))
        XCTAssertEqual(FoldMemory.turned(i, by: 180), UIEdgeInsets(top: 3, left: 4, bottom: 1, right: 2))
    }

    /// While the unfold restore lands, UIKit animations are off (no swing-away-and-back),
    /// and they always come back: when released, or on their own after the limit.
    @MainActor func testUnfoldHoldsAnimationsOffThenBack() {
        XCTAssertTrue(UIView.areAnimationsEnabled)
        FoldOrientation.holdAnimations()
        XCTAssertFalse(UIView.areAnimationsEnabled)
        FoldOrientation.releaseAnimations()
        XCTAssertTrue(UIView.areAnimationsEnabled)
        XCTAssertNil(FoldOrientation.animationHold)

        FoldOrientation.holdAnimations(limit: 0.2)
        XCTAssertFalse(UIView.areAnimationsEnabled)
        let back = expectation(description: "animations back on")
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) {
            XCTAssertTrue(UIView.areAnimationsEnabled)
            back.fulfill()
        }
        wait(for: [back], timeout: 2)
    }
}
