// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

@MainActor
final class OfflineStartTests: XCTestCase {
    private var folder: URL!
    private var cloud: FolderCloud!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent("OfflineStart-\(UUID().uuidString)")
        cloud = try FolderCloud(folder: folder.appendingPathComponent("Cloud"))
    }

    override func tearDownWithError() throws { try? FileManager.default.removeItem(at: folder) }

    func testNoNetworkStartsWithoutAskingOrTryingTheCloud() async {
        var tried = false
        let outcome = await StartCheck.run(offline: true) { tried = true; return SyncReport() }
        XCTAssertEqual(outcome, .offline)
        XCTAssertFalse(tried)
    }

    func testCloudThatAnswersIsReady() async {
        let outcome = await StartCheck.run(offline: false) { SyncReport() }
        XCTAssertEqual(outcome, .ready)
    }

    func testCloudFailingWithANetworkAsks() async {
        let outcome = await StartCheck.run(offline: false) { throw SyncError.unavailable("no answer") }
        guard case .warning = outcome else { return XCTFail("\(outcome)") }
    }

    func testSlowCloudAsksAfterTheTimeoutWithoutWaitingForIt() async {
        let start = Date()
        let outcome = await StartCheck.run(offline: false, timeout: 0.2) {
            try? await Task.sleep(nanoseconds: 5_000_000_000)
            return SyncReport()
        }
        guard case .warning = outcome else { return XCTFail("\(outcome)") }
        XCTAssertLessThan(Date().timeIntervalSince(start), 2)
    }

    func testTheShippedTimeoutIsShort() { XCTAssertEqual(StartCheck.timeout, 5) }

    /// Played offline: the next sync with a connection sends the save.
    func testOfflinePlayIsSentLater() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)

        let start = await StartCheck.run(offline: true) { XCTFail("no cloud offline"); return SyncReport() }
        XCTAssertEqual(start, .offline)
        try phone.writeSave([2], for: mine)   // played with no network

        let report = try await phone.sync(cloud)
        XCTAssertFalse(report.sent.isEmpty)
        XCTAssertEqual(cloud.record(.save(mine.sha1!))?.device, "Phone")
        _ = try await tablet.sync(cloud)
        XCTAssertEqual(tablet.save(of: theirs), [2])
    }

    /// Both devices played offline: the second to sync gets the usual choice.
    func testPlayingOfflineOnTwoDevicesIsAConflict() async throws {
        let phone = TestDevice("Phone", in: folder), tablet = TestDevice("Tablet", in: folder)
        let mine = try phone.addGame("Quest.gb", title: "QUEST")
        let theirs = try tablet.addGame("Quest.gb", title: "QUEST")
        try phone.writeSave([1], for: mine)
        _ = try await phone.sync(cloud)
        _ = try await tablet.sync(cloud)

        try phone.writeSave([2], for: mine)
        try tablet.writeSave([3], for: theirs)
        _ = try await phone.sync(cloud)
        let report = try await tablet.sync(cloud)
        XCTAssertEqual(report.conflicts.map(\.key), [.save(mine.sha1!)])
        XCTAssertEqual(tablet.save(of: theirs), [3])
        XCTAssertEqual(cloud.record(.save(mine.sha1!))?.device, "Phone")
    }
}
