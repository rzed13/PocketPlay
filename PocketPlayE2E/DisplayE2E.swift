// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Settings › Display: screen size, integer scaling and the CRT effect, then a game with them.
final class DisplayE2E: XCTestCase {
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["E2E_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    func testDisplaySettings() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-saveSyncService", "none", "-controllers.hideTouchControls", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Charlie")).firstMatch.waitForExistence(timeout: 20))
        app.buttons["Settings"].firstMatch.tap()
        app.buttons["Display"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Screen Size"].waitForExistence(timeout: 5))
        app.sliders["Screen Size"].adjust(toNormalizedSliderPosition: 0.6)
        let integer = app.switches["Integer Scaling"].firstMatch
        integer.switches.firstMatch.exists ? integer.switches.firstMatch.tap() : integer.tap()
        shot("1-screen")
        // The Game Boy family's TV effect: CRT.
        let tv = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "TV Effect")).firstMatch
        XCTAssertTrue(tv.waitForExistence(timeout: 5), "TV Effect")
        tv.tap()
        app.buttons["CRT"].firstMatch.tap()
        Thread.sleep(forTimeInterval: 0.5)
        shot("2-crt")
        app.swipeUp()
        shot("3-more")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.buttons["Done"].firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Charlie")).firstMatch.tap()
        Thread.sleep(forTimeInterval: 4)
        shot("4-game")
    }
}
