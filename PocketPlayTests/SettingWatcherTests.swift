// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

final class SettingWatcherTests: XCTestCase {
    /// Only a change to the watched setting's value calls back.
    func testCallsBackOnlyForItsOwnSetting() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SettingWatcherTests-\(UUID())"))
        var calls = 0
        let watcher = SettingWatcher(key: "display.test", defaults: defaults) { calls += 1 }
        defaults.set("other", forKey: "something.else")
        XCTAssertEqual(calls, 0)
        defaults.set("a", forKey: "display.test")
        XCTAssertEqual(calls, 1)
        defaults.set("a", forKey: "display.test")   // same value
        XCTAssertEqual(calls, 1)
        defaults.removeObject(forKey: "display.test")
        XCTAssertEqual(calls, 2)
        withExtendedLifetime(watcher) {}
    }
}
