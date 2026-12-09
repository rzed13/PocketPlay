// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// Where sync remembers what each service last agreed with this device:
/// one file per service and account, "Save Sync/<service>-<account>-v4.json",
/// so signing in to another account never starts from the first one's memory.
struct SyncStateFiles {
    let folder: URL

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Save Sync", isDirectory: true)
    }

    /// "v4": records by game SHA-1 (Delta-style). Earlier versions' files are left unused.
    func url(service: String, account: String, version: Int = 4) -> URL {
        folder.appendingPathComponent("\(service)-\(account)-v\(version).json")
    }

    /// A short, stable name for an account that doesn't reveal who it is.
    static func accountKey(_ identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
