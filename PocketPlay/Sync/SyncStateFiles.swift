// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CryptoKit
import Foundation

/// Where save sync remembers what each service last agreed with this device:
/// one file per service and account, "Save Sync/<service>-<account>-v3.json",
/// so signing in to another account never starts from the first one's memory.
struct SyncStateFiles {
    let folder: URL

    static var defaultFolder: URL {
        FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Save Sync", isDirectory: true)
    }

    /// "v3": one versioned record per game. "v2" synced files one by one.
    /// Without an account, the name files had before they were kept per account.
    func url(service: String, account: String?, version: Int = 3) -> URL {
        let name = account.map { "\(service)-\($0)" } ?? service
        return folder.appendingPathComponent("\(name)-v\(version).json")
    }

    /// Hands files from before state was kept per account to `account` (the
    /// one signed in when this build first ran), unless it already has its own.
    func adoptUnkeyedFiles(service: String, account: String) {
        let fm = FileManager.default
        for version in [2, 3] {
            let old = url(service: service, account: nil, version: version)
            let new = url(service: service, account: account, version: version)
            guard fm.fileExists(atPath: old.path), !fm.fileExists(atPath: new.path) else { continue }
            try? fm.moveItem(at: old, to: new)
        }
    }

    /// A short, stable name for an account that doesn't reveal who it is.
    static func accountKey(_ identity: String) -> String {
        SHA256.hash(data: Data(identity.utf8)).prefix(8).map { String(format: "%02x", $0) }.joined()
    }
}
