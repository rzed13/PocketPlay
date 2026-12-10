// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The widget's link: pocketplay://play/<game> starts that game. (The game's
/// ID is passed in WIDGET_GAME_ID by the script that runs this.)
final class WidgetLinkE2E: XCTestCase {
    func testPlayLinkStartsTheGame() throws {
        let id = try XCTUnwrap(ProcessInfo.processInfo.environment["WIDGET_GAME_ID"])
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none", "-controllers.hideTouchControls", "NO"]
        app.launch()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Link Blue")).firstMatch.waitForExistence(timeout: 20))
        XCUIDevice.shared.system.open(URL(string: "pocketplay://play/\(id)")!)
        let open = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Open"]
        if open.waitForExistence(timeout: 3) { open.tap() }
        XCTAssertTrue(app.otherElements["Game screen"].firstMatch.waitForExistence(timeout: 10)
                      || app.descendants(matching: .any)["Game screen"].firstMatch.waitForExistence(timeout: 5),
                      "the game opened")
    }
}
