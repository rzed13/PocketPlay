// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Link Cable: two GBA test cartridges, "Link Red" and "Link Blue", each paint
/// the top half of the screen in player 1's colour and the bottom half in
/// player 2's, as received over the cable. Linked, both screens show red over blue.
final class LinkCableE2E: XCTestCase {
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["E2E_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    func testTwoGamesLinked() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none", "-controllers.hideTouchControls", "NO"]
        app.launch()
        let red = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Link Red")).firstMatch
        XCTAssertTrue(red.waitForExistence(timeout: 20))
        red.press(forDuration: 1.2)
        let menuItem = app.buttons["Link Cable…"].firstMatch
        XCTAssertTrue(menuItem.waitForExistence(timeout: 5), "Link Cable… in the menu")
        menuItem.tap()
        let blue = app.buttons["link.partner.Link Blue"].firstMatch
        XCTAssertTrue(blue.waitForExistence(timeout: 5))
        shot("1-picker")
        blue.tap()
        let player = app.staticTexts["link.player"].firstMatch
        XCTAssertTrue(player.waitForExistence(timeout: 10))
        XCTAssertEqual(player.label, "Player 1")
        Thread.sleep(forTimeInterval: 3)
        shot("2-player1")
        app.buttons["link.switch"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Player 2"].waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.5)
        shot("3-player2")
        // Home unplugs the cable and goes back to the library.
        let home = app.descendants(matching: .any)["link.home"].firstMatch
        XCTAssertTrue(home.waitForExistence(timeout: 5), "the Home key")
        home.tap()
        XCTAssertTrue(red.waitForExistence(timeout: 10), "back in the library")
        XCTAssertFalse(app.staticTexts["link.player"].exists)
        shot("4-home")
    }
}
