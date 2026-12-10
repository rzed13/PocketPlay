// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// A walk through the library: console page dots, favorites, Game Settings,
/// search, sort and Settings › Library. The script puts homebrew test games
/// in the Files folder first (E2E_SHOTS is where screenshots go).
final class LibraryE2E: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }

    override func setUp() { continueAfterFailure = false }

    private func shot(_ name: String) {
        guard let folder = env["E2E_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) {
        if !element.waitForExistence(timeout: timeout) {
            shot("failure")
            print("E2E-SCREEN " + XCUIApplication().debugDescription.replacingOccurrences(of: "\n", with: " | "))
        }
        XCTAssertTrue(element.exists, what)
        element.tap()
    }

    private func tile(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title)).firstMatch
    }

    func testLibraryFeatures() {
        let app = XCUIApplication()
        // A fresh install (the script reinstalls it): arguments would pin the page and sort settings.
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none"]
        app.launch()
        XCTAssertTrue(tile(app, "Alpha").waitForExistence(timeout: 20), "the test games")
        // Page dots: All and one per console.
        for page in ["All", "GB", "GBA"] {
            XCTAssertTrue(app.buttons[page].firstMatch.waitForExistence(timeout: 5), "the \(page) page dot")
        }
        shot("1-recent")

        // Favorites from the game's menu.
        tile(app, "Bravo").press(forDuration: 1.2)
        if app.buttons["Remove from Favorites"].waitForExistence(timeout: 3) {
            // Starred on an earlier run: start again from unstarred.
            app.buttons["Remove from Favorites"].tap()
            tile(app, "Bravo").press(forDuration: 1.2)
        }
        tap(app.buttons["Add to Favorites"].firstMatch, "Add to Favorites")
        Thread.sleep(forTimeInterval: 1.5)   // the menu closing
        tap(app.buttons["Favorites"].firstMatch, "the Favorites page dot")
        XCTAssertTrue(app.staticTexts["Favorites"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(tile(app, "Bravo").exists)
        XCTAssertFalse(tile(app, "Alpha").exists)
        shot("2-favorites")

        // A console page by its dot.
        tap(app.buttons["GBA"].firstMatch, "the GBA page dot")
        XCTAssertTrue(app.staticTexts["GBA"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(tile(app, "Charlie").exists)
        shot("3-gba")

        // Search on All.
        tap(app.buttons["All"].firstMatch, "the All page dot")
        let search = app.searchFields.firstMatch
        if !search.waitForExistence(timeout: 3) { app.swipeDown() }
        tap(search, "the search field")
        search.typeText("brav")
        XCTAssertTrue(tile(app, "Bravo").waitForExistence(timeout: 5))
        XCTAssertFalse(tile(app, "Alpha").exists)
        shot("4-search")
        let cancel = app.buttons["Cancel"].exists ? app.buttons["Cancel"] : app.buttons["close"]
        tap(cancel.firstMatch, "end the search")

        // Sort.
        tap(app.buttons["Sort"].firstMatch, "Sort")
        tap(app.buttons["Name"].firstMatch, "Name")
        XCTAssertLessThan(tile(app, "Alpha").frame.minY + tile(app, "Alpha").frame.minX / 1000,
                          tile(app, "Charlie").frame.minY + tile(app, "Charlie").frame.minX / 1000, "A to Z")
        tap(app.buttons["Sort"].firstMatch, "Sort")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", "Name")).firstMatch, "Name again")
        Thread.sleep(forTimeInterval: 1)
        XCTAssertGreaterThan(tile(app, "Alpha").frame.minY + tile(app, "Alpha").frame.minX / 1000,
                             tile(app, "Charlie").frame.minY + tile(app, "Charlie").frame.minX / 1000, "Z to A")
        shot("5-sorted")

        // Game Settings.
        tile(app, "Alpha").press(forDuration: 1.2)
        tap(app.buttons["Game Settings"].firstMatch, "Game Settings")
        XCTAssertTrue(app.staticTexts["Settings for This Game"].waitForExistence(timeout: 5) ||
                      app.staticTexts["SETTINGS FOR THIS GAME"].exists, "the settings section")
        XCTAssertTrue(app.buttons["Add Patch…"].exists, "Add Patch")
        tap(app.switches["Favorite"].firstMatch, "the Favorite switch")
        shot("6-info")
        tap(app.buttons["Done"].firstMatch, "Done")

        // Settings › Library: Recent off.
        tap(app.buttons["Settings"].firstMatch, "Settings")
        tap(app.buttons["Library"].firstMatch, "Library settings")
        let recent = app.switches["Show All"].firstMatch
        XCTAssertTrue(recent.waitForExistence(timeout: 5))
        recent.switches.firstMatch.exists ? recent.switches.firstMatch.tap() : recent.tap()
        shot("7-settings")
        app.navigationBars.buttons.element(boundBy: 0).tap()
        tap(app.buttons["Done"].firstMatch, "Done")
        XCTAssertTrue(app.buttons["Favorites"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["All"].exists, "All turned off")
        shot("8-no-recent")
    }
}
