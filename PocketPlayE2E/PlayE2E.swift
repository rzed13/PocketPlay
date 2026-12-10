// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// A walk through the play features in the real app: pause menu tiles, a named
/// save state, a cheat, slow motion and a clip. The script puts a homebrew
/// test cartridge (E2E_TITLE) in the library first; E2E_SHOTS is where
/// screenshots go.
final class PlayE2E: XCTestCase {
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

    private func openMenu(_ app: XCUIApplication) {
        // The skin's Menu button (bottom left) is drawn, not an accessibility element.
        // E2E_MENU="x,y" for another layout (the Duo's Menu key sits mid-screen).
        let menu = (env["E2E_MENU"] ?? "0.078,0.928").split(separator: ",").compactMap { Double($0) }
        app.coordinate(withNormalizedOffset: CGVector(dx: menu[0], dy: menu[1])).tap()
        XCTAssertTrue(app.buttons["Save States"].firstMatch.waitForExistence(timeout: 5), "the pause menu")
    }

    func testPlayFeatures() {
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-audioFollowSilentMode", "YES", "-rewind.enabled", "YES", "-autoStates.enabled", "YES",
                               "-saveSyncService", "none", "-controllers.hideTouchControls", "NO"]
        app.launch()
        tap(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", env["E2E_TITLE"] ?? "Smoke Test")).firstMatch,
            "the test game", timeout: 20)
        Thread.sleep(forTimeInterval: 3)
        shot("1-playing")
        let rewind = app.descendants(matching: .any)["Rewind"].firstMatch
        if !rewind.waitForExistence(timeout: 5) { print("E2E-SCREEN " + app.debugDescription.replacingOccurrences(of: "\n", with: " | ")) }
        XCTAssertTrue(rewind.exists, "the rewind button (rewind is on)")
        rewind.press(forDuration: 1.5)

        openMenu(app)
        for tile in ["Slow Motion", "Cheats", "Record Clip", "Save States"] {
            XCTAssertTrue(app.buttons[tile].firstMatch.waitForExistence(timeout: 5), "\(tile) in the pause menu")
        }
        XCTAssertFalse(app.buttons["8x"].exists, "no 8x")
        shot("2-menu")

        // A named save state.
        tap(app.buttons["Save States"].firstMatch, "Save States")
        tap(app.buttons["New Save State"].firstMatch, "New Save State")
        Thread.sleep(forTimeInterval: 2)
        // Named with the date; renamed from its menu (touch and hold).
        let row = app.staticTexts.matching(NSPredicate(format: "label CONTAINS ' at '")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5), "the new state's row")
        row.press(forDuration: 1.2)
        tap(app.buttons["Rename"].firstMatch, "Rename")
        let field = app.alerts.textFields.firstMatch
        tap(field, "the name field")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 80) + "Before the boss")
        tap(app.alerts.buttons["Save"].firstMatch, "Save in the name alert")
        // (The simulator's keyboard sometimes leaves a little of the old name; the new one is what counts.)
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Before the boss'")).firstMatch
                        .waitForExistence(timeout: 10), "the new state in the list")
        shot("3-states")
        tap(app.buttons["Done"].firstMatch, "Done")

        // A cheat.
        if !app.buttons["Cheats"].firstMatch.exists { openMenu(app) }
        tap(app.buttons["Cheats"].firstMatch, "Cheats")
        tap(app.buttons["Add Cheat"].firstMatch, "Add Cheat")
        let name = app.textFields["Name"].firstMatch
        tap(name, "the cheat's name")
        name.typeText("Test code")
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Type' OR label == 'GameShark'")).firstMatch, "the type picker")
        // GB and GBC: a Game Genie code. GBA (E2E_GBA set): a CodeBreaker one.
        let gba = env["E2E_GBA"] == "1"
        tap(app.buttons[gba ? "CodeBreaker" : "Game Genie"].firstMatch, gba ? "CodeBreaker" : "Game Genie")
        tap(app.textViews.firstMatch, "the code")
        app.textViews.firstMatch.typeText(gba ? "82000000 0001" : "771-5DF")
        shot("4-cheat-editor")
        tap(app.buttons["Save"].firstMatch, "Save the cheat")
        XCTAssertTrue(app.switches.matching(NSPredicate(format: "label CONTAINS 'Test code'")).firstMatch.waitForExistence(timeout: 5),
                      "the cheat in the list")
        shot("5-cheats")
        tap(app.buttons["Done"].firstMatch, "Done")

        // A short clip, then slow motion.
        if !app.buttons["Record Clip"].firstMatch.exists { openMenu(app) }
        tap(app.buttons["Record Clip"].firstMatch, "Record Clip")
        Thread.sleep(forTimeInterval: 3)
        openMenu(app)
        tap(app.buttons["Stop Recording"].firstMatch, "Stop Recording")
        addUIInterruptionMonitor(withDescription: "Photos") { alert in
            for label in ["Allow Full Access", "Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].firstMatch.tap(); return true
            }
            return false
        }
        Thread.sleep(forTimeInterval: 4)
        app.tap()
        shot("6-after-clip")
        if !app.buttons["Slow Motion"].firstMatch.exists { openMenu(app) }
        tap(app.buttons["Slow Motion"].firstMatch, "Slow Motion")
    }
}
