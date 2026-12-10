// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The user guide shows once on first launch; Settings › Hardware has the new switches.
final class GuideE2E: XCTestCase {
    func testGuideShowsOnceThenHardwareSettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "NO", "-saveSyncService", "none"]
        app.launch()
        XCTAssertTrue(app.staticTexts["Welcome to PocketPlay"].waitForExistence(timeout: 20), "the guide opens")
        let next = app.buttons["guide.next"]
        for _ in 0..<12 where next.label == "Next" { next.tap() }
        XCTAssertTrue(app.staticTexts["3DS Games"].waitForExistence(timeout: 5), "the last page")
        XCTAssertEqual(next.label, "Start Playing")
        next.tap()
        XCTAssertTrue(app.buttons["Settings"].firstMatch.waitForExistence(timeout: 10), "back in the library")
        app.terminate()

        // Once only: the next launch goes straight to the library (no forced flag this time).
        app.launchArguments = ["-silentAudio", "YES", "-saveSyncService", "none"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        XCTAssertFalse(app.staticTexts["Welcome to PocketPlay"].waitForExistence(timeout: 3), "not shown again")

        settings.tap()
        XCTAssertTrue(app.switches["Haptic Feedback"].firstMatch.waitForExistence(timeout: 5))
        let hardware = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Hardware")).firstMatch
        for _ in 0..<6 where !(hardware.exists && hardware.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        if !hardware.waitForExistence(timeout: 5) { print("E2E-SCREEN " + app.debugDescription.replacingOccurrences(of: "\n", with: " | ")) }
        XCTAssertTrue(hardware.exists, "Settings › Hardware")
        hardware.tap()
        for name in ["Use Phone Motion", "Rumble", "Use Microphone for DS", "Battery Saver in Low Power Mode"] {
            XCTAssertTrue(app.switches[name].firstMatch.waitForExistence(timeout: 5), name)
        }
        XCTAssertEqual(app.switches["Use Microphone for DS"].firstMatch.value as? String, "0", "the microphone starts off")
        XCTAssertEqual(app.switches["Rumble"].firstMatch.value as? String, "1")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        let guide = app.buttons["User Guide"].firstMatch
        for _ in 0..<6 where !(guide.exists && guide.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        guide.tap()
        XCTAssertTrue(app.staticTexts["Welcome to PocketPlay"].waitForExistence(timeout: 5), "the guide from Settings")
        app.terminate()
    }
}
