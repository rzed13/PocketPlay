// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import EmuCore
@testable import PocketPlay

/// A 3DS game's save, step by step as a game does it, in the app's own folder layout
/// (Application Support/3DS), then packed into PocketPlay's one save file and back.
final class N3DSSaveTests: XCTestCase {
    func testSaveStepsInTheAppsFolders() throws {
        let folder = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("3DS-selftest", isDirectory: true)
        try? FileManager.default.removeItem(at: folder)
        defer { try? FileManager.default.removeItem(at: folder) }
        var report = [CChar](repeating: 0, count: 8192)
        let ok = emu_3ds_self_test_saves(folder.path, &report, report.count)
        let text = String(cString: report)
        print(text)
        add(XCTAttachment(string: text))
        XCTAssertTrue(ok, text)
    }
}
