// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Settings › Credits: seven taps on Version turn Screen Details on, seven more turn it off.
final class CreditsE2E: XCTestCase {
    func testVersionSevenTapsTogglesScreenDetails() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let credits = app.buttons["Credits"].firstMatch
        // Scroll the Settings list itself (on the Duo it is a sheet over the library).
        let list = app.switches["Haptic Feedback"].firstMatch
        XCTAssertTrue(list.waitForExistence(timeout: 5))
        for _ in 0..<6 where !(credits.exists && credits.isHittable) {
            app.buttons["Gameplay"].firstMatch.swipeUp()
        }
        credits.tap()
        let version = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Version")).firstMatch
        XCTAssertTrue(version.waitForExistence(timeout: 5), "Version button")
        let note = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "Screen details on")).firstMatch
        let startedOn = note.exists
        for _ in 0..<7 { version.tap() }
        XCTAssertTrue(startedOn ? note.waitForNonExistence(timeout: 3) : note.waitForExistence(timeout: 3), "first 7 taps toggle")
        for _ in 0..<7 { version.tap() }
        XCTAssertTrue(startedOn ? note.waitForExistence(timeout: 3) : note.waitForNonExistence(timeout: 3), "next 7 taps toggle back")
    }
}
