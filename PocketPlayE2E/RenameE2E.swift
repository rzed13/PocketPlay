// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Renaming a SNES game through its menu, to names with spaces, apostrophes,
/// path characters, a case change and another game's name, then back. The app
/// must stay up and show each new name. Needs the homebrew "Test SNES" (and
/// "Test GB") in the library.
final class RenameE2E: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func tile(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title)).firstMatch
    }

    private func rename(_ app: XCUIApplication, from old: String, to new: String) {
        let game = tile(app, old)
        XCTAssertTrue(game.waitForExistence(timeout: 10), "tile \(old)")
        game.press(forDuration: 1.2)
        let item = app.buttons["Rename"].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 5), "Rename in the menu")
        item.tap()
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText(new)
        app.alerts.buttons["Save"].tap()
        Thread.sleep(forTimeInterval: 2.5)   // the widget shelf writes a second later
        XCTAssertEqual(app.state, .runningForeground, "the app is still running after renaming to \(new)")
        XCTAssertTrue(tile(app, new).waitForExistence(timeout: 5), "shows \(new)")
    }

    func testRenameSNESGame() {
        let app = XCUIApplication()
        let env = ProcessInfo.processInfo.environment
        // With Save Sync to a shared folder when E2E_CLOUD is given (the rename then syncs).
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES"] + (env["E2E_CLOUD"].map {
            ["-saveSyncService", "sharedFolder", "-sync.sharedFolderPath", $0, "-sync.deviceName", "Simulator",
             "-gameSync.enabled", env["E2E_GAMES"] ?? "NO"]
        } ?? ["-saveSyncService", "none"])
        app.launch()
        // E2E_PAGE / E2E_GAME pick another game (default the SNES test game).
        let page = app.buttons[env["E2E_PAGE"] ?? "SNES"].firstMatch
        XCTAssertTrue(page.waitForExistence(timeout: 20))
        page.tap()
        let start = env["E2E_GAME"] ?? "Test SNES"
        var name = start
        for next in ["Super Mario World", "Mario's World: 2/3", "mario's world: 2/3", "Test GBC", start] {
            rename(app, from: name, to: next)
            name = next
        }
    }
}
