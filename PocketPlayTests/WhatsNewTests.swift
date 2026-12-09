// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

final class WhatsNewTests: XCTestCase {
    let notes = ["0.5.1", "0.5.0", "0.4.10", "0.4.9", "0.4.1"].map { ReleaseNotes(version: $0, notes: ["x"]) }

    func testShownOnceAfterAnUpdateWithEverySkippedVersionNewestFirst() {
        XCTAssertEqual(ReleaseNotes.toShow(after: "0.4.9", current: "0.5.1", from: notes).map(\.version), ["0.5.1", "0.5.0", "0.4.10"])
        XCTAssertEqual(ReleaseNotes.toShow(after: "0.5.0", current: "0.5.1", from: notes).map(\.version), ["0.5.1"])
        XCTAssertTrue(ReleaseNotes.toShow(after: nil, current: "0.5.1", from: notes).isEmpty, "fresh install")
        XCTAssertTrue(ReleaseNotes.toShow(after: "0.5.1", current: "0.5.1", from: notes).isEmpty, "same version")
        XCTAssertTrue(ReleaseNotes.toShow(after: "0.6.0", current: "0.5.1", from: notes).isEmpty, "went back")
    }

    func testTrackerRecordsTheVersion() {
        let store = UserDefaults(suiteName: "WhatsNewTests")!
        store.removePersistentDomain(forName: "WhatsNewTests")
        XCTAssertTrue(WhatsNewTracker.pending(store, current: "0.5.0", installedBefore: false).isEmpty, "a fresh install shows nothing")
        XCTAssertEqual(store.string(forKey: WhatsNewTracker.lastVersionKey), "0.5.0")
        XCTAssertTrue(WhatsNewTracker.pending(store, current: "0.5.0", installedBefore: true).isEmpty, "only once")
        store.removePersistentDomain(forName: "WhatsNewTests")
        let current = ReleaseNotes.currentVersion
        XCTAssertEqual(WhatsNewTracker.pending(store, current: current, installedBefore: true).map(\.version), [current],
                       "an update from a version that didn't note itself shows this version")
    }

    func testEveryVersionHasNotes() {
        XCTAssertFalse(ReleaseNotes.all.isEmpty)
        XCTAssertTrue(ReleaseNotes.all.contains { $0.version == ReleaseNotes.currentVersion }, "notes for \(ReleaseNotes.currentVersion)")
        XCTAssertTrue(ReleaseNotes.all.allSatisfy { !$0.notes.isEmpty })
    }
}
