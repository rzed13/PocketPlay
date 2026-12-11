// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Settings › Import from Delta: the page shows, and Choose Saves opens the Files picker.
final class DeltaImportE2E: XCTestCase {
    func testImportFromDeltaPage() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none"]
        app.launch()
        let settings = app.buttons["Settings"].firstMatch
        XCTAssertTrue(settings.waitForExistence(timeout: 20))
        settings.tap()
        let link = app.buttons["Import from Delta"].firstMatch
        for _ in 0..<6 where !(link.exists && link.isHittable) { app.collectionViews.firstMatch.swipeUp() }
        XCTAssertTrue(link.waitForExistence(timeout: 5), "Settings › Import from Delta")
        link.tap()
        XCTAssertTrue(app.staticTexts["Good to know"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "delta-import"; shot.lifetime = .keepAlways
        add(shot)
        app.buttons["Choose Saves…"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Cancel"].firstMatch.waitForExistence(timeout: 10), "the Files picker opens")
        app.terminate()
    }
}
