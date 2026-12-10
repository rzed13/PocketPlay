// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// Library › ♫: the test soundtracks (copied into Files › PocketPlay › Music
/// by the script that runs this) listed and played.
final class SoundtrackE2E: XCTestCase {
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["E2E_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    func testPlayASoundtrack() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none"]
        app.launch()
        let music = app.buttons["Soundtracks"].firstMatch
        XCTAssertTrue(music.waitForExistence(timeout: 20))
        music.tap()
        let gba = app.buttons["soundtrack.GBA.Test Tones"].firstMatch
        XCTAssertTrue(gba.waitForExistence(timeout: 5), "the GBA rip is listed")
        shot("1-soundtracks")
        gba.tap()
        Thread.sleep(forTimeInterval: 1)
        shot("1b-tracks")
        let high = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "High")).firstMatch
        XCTAssertTrue(high.waitForExistence(timeout: 5), "the tracks, titled from their tags")
        high.tap()
        let detail = app.staticTexts["nowplaying.detail"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        Thread.sleep(forTimeInterval: 1.2)
        XCTAssertFalse(detail.label.hasSuffix("0:00"), "the time moves on: \(detail.label)")
        // Pause before the five-second test track ends.
        app.buttons["Pause"].firstMatch.tap()
        shot("2-paused")
        XCTAssertTrue(app.buttons["Play"].firstMatch.waitForExistence(timeout: 3))
    }
}
