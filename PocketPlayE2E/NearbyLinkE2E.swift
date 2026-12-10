// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest

/// The link cable between two phones, on two simulators at once: one runs
/// testHost (Link Red, player 1), the other testJoin (Link Blue, player 2).
/// Linked, each phone's screen shows red over blue: what both games sent.
/// Skipped unless E2E_NEARBY is set (it needs the other simulator).
final class NearbyLinkE2E: XCTestCase {
    private func shot(_ name: String) {
        guard let folder = ProcessInfo.processInfo.environment["E2E_SHOTS"] else { return }
        try? XCUIScreen.main.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: folder + "/\(name).png"))
    }

    private func openNearby(_ title: String) throws -> XCUIApplication {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["E2E_NEARBY"] != nil, "needs two simulators")
        continueAfterFailure = false
        // The first time, iOS asks whether PocketPlay may find devices on the local network.
        addUIInterruptionMonitor(withDescription: "Local network") { alert in
            for label in ["Allow", "OK"] where alert.buttons[label].exists {
                alert.buttons[label].tap()
                return true
            }
            return false
        }
        let app = XCUIApplication()
        app.launchArguments = ["-silentAudio", "YES", "-userGuideShown", "YES", "-saveSyncService", "none", "-controllers.hideTouchControls", "NO"]
        app.launch()
        let game = app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", title)).firstMatch
        XCTAssertTrue(game.waitForExistence(timeout: 20))
        game.press(forDuration: 1.2)
        app.buttons["Link Cable…"].firstMatch.tap()
        let nearby = app.buttons["link.nearby"].firstMatch
        XCTAssertTrue(nearby.waitForExistence(timeout: 5))
        nearby.tap()
        return app
    }

    private func waitUntilLinked(_ app: XCUIApplication, _ name: String) {
        let status = app.staticTexts["nearby.status"].firstMatch
        XCTAssertTrue(status.waitForExistence(timeout: 60), "linked")
        XCTAssertTrue(status.label.contains("linked with"), status.label)
        Thread.sleep(forTimeInterval: 5)
        shot("\(name)-linked")
        XCTAssertTrue(status.label.contains("linked with"), "still linked: \(status.label)")
    }

    func testHost() throws {
        let app = try openNearby("Link Red")
        let peer = app.buttons["nearby.peer.Link Blue"].firstMatch
        for _ in 0..<12 where !peer.exists { app.tap(); _ = peer.waitForExistence(timeout: 5) }   // lets the monitor run
        XCTAssertTrue(peer.waitForExistence(timeout: 30), "the other phone shows up")
        shot("host-1-lobby")
        peer.tap()
        waitUntilLinked(app, "host-2")
        XCTAssertTrue(app.staticTexts["nearby.status"].label.hasPrefix("Player 1"))
        // Home: unplug and back to the library; the other phone plays on alone.
        app.descendants(matching: .any)["link.home"].firstMatch.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label ENDSWITH %@", "Link Red")).firstMatch
            .waitForExistence(timeout: 10))
    }

    func testJoin() throws {
        let app = try openNearby("Link Blue")
        let accept = app.alerts.buttons["Link"].firstMatch
        for _ in 0..<12 where !accept.exists { app.tap(); _ = accept.waitForExistence(timeout: 5) }
        XCTAssertTrue(accept.waitForExistence(timeout: 30), "asked to link")
        shot("join-1-asked")
        accept.tap()
        waitUntilLinked(app, "join-2")
        XCTAssertTrue(app.staticTexts["nearby.status"].label.hasPrefix("Player 2"))
        // The host goes home: this phone carries on alone.
        let status = app.staticTexts["nearby.status"].firstMatch
        let alone = NSPredicate(format: "label CONTAINS %@", "playing alone")
        expectation(for: alone, evaluatedWith: status)
        waitForExpectations(timeout: 40)
        shot("join-3-alone")
    }
}
