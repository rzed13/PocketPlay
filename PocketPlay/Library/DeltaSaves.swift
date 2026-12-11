// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// What PocketPlay knows of the battery saves the Delta emulator makes.
///
/// Delta's "Export Save File" writes the game's raw save ("<Game>.sav"), the same bytes
/// PocketPlay keeps. With Delta Sync (Dropbox or Google Drive) each game's save is a file
/// named "GameSave-<SHA-1 of the game file>", with no extension. Delta's save states
/// (.svs) are not read: they belong to Delta's own cores, and Delta itself says they
/// can't be reliably imported anywhere else.
enum DeltaSave {
    /// "GameSave-<40 hex digits>", with or without an extension.
    private static let syncedName = try! NSRegularExpression(pattern: #"^GameSave-([0-9a-f]{40})(\.[a-z0-9]{1,8})?$"#,
                                                             options: [.caseInsensitive])

    /// The SHA-1 of the game a Delta Sync save file belongs to, or nil if the name isn't one.
    static func gameHash(inName name: String) -> String? {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = syncedName.firstMatch(in: name, range: range), let hash = Range(match.range(at: 1), in: name) else { return nil }
        return String(name[hash]).lowercased()
    }

    /// Whether a file is a battery save: .sav, .srm and DeSmuME's .dsv, or a Delta Sync name.
    static func isSaveFile(_ name: String) -> Bool {
        let ext = (name as NSString).pathExtension.lowercased()
        return GameLibrary.saveExtensions.contains(ext) || ext == "dsv" || gameHash(inName: name) != nil
    }

    private static let dsvMarker = Data("|<--Snip above here to create a raw sav by excluding this DeSmuME savedata footer:".utf8)
    private static let dsvEnd = Data("|-DESMUME SAVE-|".utf8)

    /// A DS save as DeSmuME (.dsv) writes it is the raw save followed by a footer; the raw save is
    /// what PocketPlay keeps. A file without the footer is returned as it is.
    static func rawSave(from data: Data) -> Data {
        guard data.suffix(dsvEnd.count) == dsvEnd,
              let marker = data.range(of: dsvMarker, options: .backwards) else { return data }
        return data.prefix(marker.lowerBound)
    }
}

/// What taking a save for a game did.
enum SaveImportOutcome: Equatable {
    /// Now the game's save (it had none, or only a blank one).
    case added
    /// The game already has exactly this save.
    case same
    /// The game has a different save: kept aside until the player chooses.
    case needsChoice
    /// The game is open, or not ready: nothing changed.
    case unavailable
}
