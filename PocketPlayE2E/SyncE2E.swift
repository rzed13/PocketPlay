// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Steps of the multi-simulator sync check, each driving the real app's UI.
/// A script on the Mac runs them on several simulators in turn, sets up files
/// between them and checks the results; it passes these in the environment:
/// E2E_CLOUD (the shared folder), E2E_DEVICE (the device's name), E2E_GAMES
/// (Sync Games), E2E_OFFLINE, E2E_TITLE and E2E_NEW_TITLE.
final class SyncE2E: XCTestCase {
    private var env: [String: String] { ProcessInfo.processInfo.environment }
    private var title: String { env["E2E_TITLE"] ?? "" }

    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "sharedFolder",
                               "-sync.sharedFolderPath", env["E2E_CLOUD"] ?? "",
                               "-sync.deviceName", env["E2E_DEVICE"] ?? "Simulator",
                               "-gameSync.enabled", env["E2E_GAMES"] ?? "YES",
                               "-sync.sharedFolderOffline", env["E2E_OFFLINE"] ?? "NO",
                               "-sync.sharedFolderLatency", env["E2E_LATENCY"] ?? "0"]
        app.launch()
        return app
    }

    private func game(_ app: XCUIApplication, _ title: String) -> XCUIElement {
        let cell = app.staticTexts[title].firstMatch
        XCTAssertTrue(cell.waitForExistence(timeout: 15), "\(title) in the library")
        return cell
    }

    private func tap(_ element: XCUIElement, _ what: String, timeout: TimeInterval = 10) {
        if !element.waitForExistence(timeout: timeout) {
            // What was on screen instead, for the script's log.
            try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: (env["E2E_CLOUD"] ?? "/tmp") + "/../ui-failure.png"))
            print("E2E-SCREEN " + XCUIApplication().debugDescription.replacingOccurrences(of: "\n", with: " | "))
        }
        XCTAssertTrue(element.exists, what)
        element.tap()
    }

    private func menu(_ app: XCUIApplication, _ item: String) {
        game(app, title).press(forDuration: 1.2)
        tap(app.buttons[item].firstMatch, "\(item) in the menu")
    }

    /// Lets the sync started on opening finish.
    private func settle(_ seconds: TimeInterval = 8) { Thread.sleep(forTimeInterval: seconds) }

    /// Opens the app and lets it sync.
    func testOpen() {
        _ = launch()
        settle()
    }

    /// Plays a game for a few seconds, then leaves it (Home), as a player would.
    func testPlay() {
        let app = launch()
        settle()
        game(app, title).tap()
        Thread.sleep(forTimeInterval: 6)
        XCTAssertFalse(app.staticTexts["Getting your save…"].exists, "a game with a save here starts at once")
        let home = app.buttons["Home"].firstMatch
        if home.waitForExistence(timeout: 3) { home.tap() } else { app.terminate(); return }
        settle()
    }

    /// The Files app had a different save dropped in for a game: use it.
    func testUseAddedSave() {
        let app = launch()
        let use = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Use '")).firstMatch
        tap(use, "asked whether to use the save added", timeout: 20)
        settle()
    }

    /// A save matching no game is asked about.
    func testUnmatchedSaveIsAskedAbout() {
        let app = launch()
        XCTAssertTrue(app.navigationBars["Save Added"].waitForExistence(timeout: 20), "asked which game it's for")
        tap(app.buttons[title].firstMatch, "the game in the list")
        settle()
    }

    func testRename() {
        let app = launch()
        settle()
        menu(app, "Rename")
        let field = app.textFields.firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 40))
        field.typeText(env["E2E_NEW_TITLE"] ?? "Renamed")
        app.alerts.buttons["Save"].tap()
        XCTAssertTrue(app.staticTexts[env["E2E_NEW_TITLE"] ?? "Renamed"].waitForExistence(timeout: 5))
        settle()
    }

    func testDeleteGame() {
        let app = launch()
        settle()
        menu(app, "Delete")
        settle()
    }

    func testDeleteSave() {
        let app = launch()
        settle()
        menu(app, "Delete Save…")
        tap(app.buttons["Delete"].firstMatch, "confirm")
        settle()
    }

    private func openCloudGames(_ app: XCUIApplication) {
        tap(app.buttons["Settings"].firstMatch, "Settings")
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Save Sync'")).firstMatch
        XCTAssertTrue(app.navigationBars.firstMatch.waitForExistence(timeout: 5))
        for _ in 0..<6 where !(row.exists && row.isHittable) { app.swipeUp() }
        tap(row, "Save Sync")
        let link = app.buttons["ROMs"].firstMatch
        for _ in 0..<6 where !link.isHittable { app.swipeUp() }
        tap(link, "ROMs")
        settle(4)
    }

    /// Restores whatever Recently Deleted (games or saves) lists first.
    func testRestore() {
        let app = launch()
        settle()
        openCloudGames(app)
        let restore = app.buttons.matching(NSPredicate(format: "label == 'Restore' OR label ENDSWITH ', Restore'")).firstMatch
        for _ in 0..<6 where !restore.isHittable { app.swipeUp() }
        tap(restore, "Restore")
        settle(10)
    }

    func testDownloadAll() {
        let app = launch()
        settle()
        openCloudGames(app)
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Download All'")).firstMatch
        tap(all, "Download All")
        tap(app.buttons["Download"].firstMatch, "confirm")
        settle(10)
    }

    /// Opens a conflicted game and keeps the copy whose button starts with E2E_KEEP.
    func testChooseCopy() {
        let app = launch()
        settle()
        game(app, title).tap()
        let keep = app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", env["E2E_KEEP"] ?? "This iPhone")).firstMatch
        tap(keep, "the copy to keep")
        settle()
    }

    /// Starts a game right after opening the app, while its sync is still running:
    /// "Syncing save…" shows, then the game starts on its own.
    func testStartDuringSync() {
        let app = launch()
        game(app, title).tap()
        XCTAssertTrue(app.descendants(matching: .any)["Syncing save…"].waitForExistence(timeout: 3), "Syncing save… shown")
        let gone = NSPredicate(format: "exists == false")
        expectation(for: gone, evaluatedWith: app.descendants(matching: .any)["Syncing save…"])
        waitForExpectations(timeout: 60)
        Thread.sleep(forTimeInterval: 4)
        let home = app.buttons["Home"].firstMatch
        if home.waitForExistence(timeout: 3) { home.tap() }
        settle(15)
    }

    /// The same with a very slow cloud: after 8 seconds, Play Now starts it from this device's save.
    func testSlowSyncPlayNow() {
        let app = launch()
        game(app, title).tap()
        XCTAssertTrue(app.descendants(matching: .any)["Syncing save…"].waitForExistence(timeout: 3))
        tap(app.buttons["Play Now"].firstMatch, "Play Now after a while", timeout: 15)
        Thread.sleep(forTimeInterval: 3)
        app.terminate()
    }
}
