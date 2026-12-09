// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Folding the foldable shut sleeps a DS or 3DS game unless playing closed is on.
final class DuoLidTests: XCTestCase {
    let closed = (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84))
    let closedSideways = (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 21, right: 0))
    let open = (CGSize(width: 669, height: 951), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84))
    let phone = (CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))

    func testOnlyTwoScreenGamesOnTheShutFoldableSleep() {
        for platform in [GamePlatform.nds, .n3ds] {
            for (size, insets) in [closed, closedSideways] {
                XCTAssertTrue(DuoLid.sleeps(platform: platform, size: size, insets: insets, pauses: true), "\(platform) \(size)")
                XCTAssertFalse(DuoLid.sleeps(platform: platform, size: size, insets: insets, pauses: false), "\(platform) \(size): playing closed")
            }
            for (size, insets) in [open, phone] {
                XCTAssertFalse(DuoLid.sleeps(platform: platform, size: size, insets: insets, pauses: true), "\(platform) \(size)")
            }
        }
        for platform in [GamePlatform.gb, .gba, .snes] {
            XCTAssertFalse(DuoLid.sleeps(platform: platform, size: closed.0, insets: closed.1, pauses: true), "\(platform)")
        }
    }

    func testShuttingPausesAndOpeningResumesOnlyWhatTheLidPaused() {
        var lid = DuoLid()
        XCTAssertTrue(lid.shut(paused: false, editing: false))
        XCTAssertTrue(lid.opened(menuOpen: false, editing: false))
        // Already paused by the player: the lid leaves it paused.
        XCTAssertFalse(lid.shut(paused: true, editing: false))
        XCTAssertFalse(lid.opened(menuOpen: false, editing: false))
        // The menu opened meanwhile: opening the lid leaves the menu up.
        XCTAssertTrue(lid.shut(paused: false, editing: false))
        XCTAssertFalse(lid.opened(menuOpen: true, editing: false))
        XCTAssertFalse(lid.pausedByLid)
    }

    /// The closed case fills the cover screen in the console's proportions, either way up,
    /// with the hinge across its top and both lights on the hinge.
    func testClosedCaseLayout() {
        for (size, insets) in [closed, closedSideways] {
            let l = ClosedLidLayout(size: size, insets: insets)
            let bounds = CGRect(origin: .zero, size: size)
            XCTAssertTrue(bounds.contains(l.lid), "\(size)")
            XCTAssertEqual(l.lid.width / l.lid.height, ClosedLidLayout.aspect, accuracy: 0.02, "\(size): proportions")
            XCTAssertGreaterThan(l.lid.width, min(size.width, size.height * ClosedLidLayout.aspect) * 0.85, "\(size): as large as fits")
            if let camera = SkinLayout.coverCamera(size: size, insets: insets) {
                XCTAssertFalse(l.lid.intersects(camera), "\(size): clear of the camera")
            }
            XCTAssertEqual(l.hinge.minY, l.lid.minY, accuracy: 0.5, "\(size): hinge along the top")
            XCTAssertTrue(l.lid.contains(l.hinge) && l.lid.contains(l.panel), "\(size)")
            XCTAssertGreaterThanOrEqual(l.panel.minY, l.hinge.maxY, "\(size): panel below the hinge")
            for light in [l.powerLight, l.chargeLight] {
                XCTAssertTrue(l.hinge.contains(light), "\(size): lights on the hinge")
            }
            XCTAssertFalse(l.powerLight.intersects(l.chargeLight), "\(size)")
            XCTAssertLessThan(l.powerLight.midX, l.chargeLight.midX, "\(size): power, then charge")
        }
    }

    /// The cover screen's own skin (used when playing closed): both screens as big as fit,
    /// a narrow gap between them, Menu and Home separate keys.
    func testCoverScreenSkinForPlayingClosed() {
        for platform in [GamePlatform.nds, .n3ds] {
            for (size, insets) in [closed, closedSideways] {
                let l = SkinLayout(size: size, insets: insets, platform: platform)
                XCTAssertEqual(l.dsLook, .clamshell, "\(platform) \(size)")
                XCTAssertFalse(l.menu.isEmpty || l.home.isEmpty, "\(platform) \(size): Menu and Home")
                XCTAssertFalse(l.menu.intersects(l.home), "\(platform) \(size): separate keys")
                XCTAssertFalse(l.upperScreen.intersects(l.lowerScreen), "\(platform) \(size)")
                XCTAssertGreaterThan(l.lowerScreen.width, size.width * (size.width > size.height ? 0.3 : 0.5), "\(platform) \(size): big screens")
            }
        }
    }
}
