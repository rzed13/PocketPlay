// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// Leaving the app pauses the game; coming back resumes it with no pause menu.
final class BackgroundPauseTests: XCTestCase {
    func testLeavingPausesAndComingBackResumes() {
        var pause = BackgroundPause()
        XCTAssertTrue(pause.left(paused: false, editing: false))
        XCTAssertTrue(pause.returned(menuOpen: false, editing: false))
        XCTAssertFalse(pause.pausedByLeaving)
    }

    /// Control Center, then the home screen: two notices on the way out, one resume.
    func testSeveralNoticesOnTheWayOutResumeOnce() {
        var pause = BackgroundPause()
        XCTAssertTrue(pause.left(paused: false, editing: false))   // inactive
        XCTAssertFalse(pause.left(paused: true, editing: false))   // background: already paused
        XCTAssertTrue(pause.returned(menuOpen: false, editing: false))
        XCTAssertFalse(pause.returned(menuOpen: false, editing: false), "a second return does nothing")
    }

    func testAGamePausedWithTheMenuStaysPaused() {
        var pause = BackgroundPause()
        XCTAssertFalse(pause.left(paused: true, editing: false))
        XCTAssertFalse(pause.returned(menuOpen: true, editing: false))
    }

    func testEditingTheLayoutStaysPaused() {
        var pause = BackgroundPause()
        XCTAssertFalse(pause.left(paused: true, editing: true))
        XCTAssertFalse(pause.returned(menuOpen: false, editing: true))
    }

    /// The player opened the menu from a notice while away (e.g. a sync prompt): it stays open.
    func testMenuOpenedWhileAwayStaysPaused() {
        var pause = BackgroundPause()
        XCTAssertTrue(pause.left(paused: false, editing: false))
        XCTAssertFalse(pause.returned(menuOpen: true, editing: false))
        XCTAssertFalse(pause.pausedByLeaving)
    }
}
