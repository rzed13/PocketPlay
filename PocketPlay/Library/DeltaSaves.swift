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
    /// "GameSave-<40 hex digits>" (with or without an extension), or "<40 hex digits>.<extension>"
    /// as a Delta export of a DS save can be named.
    private static let syncedName = try! NSRegularExpression(
        pattern: #"^(?:GameSave-([0-9a-f]{40})(?:\.[a-z0-9]{1,8})?|([0-9a-f]{40})\.[a-z0-9]{1,8})$"#, options: [.caseInsensitive])

    /// The identifier a Delta file name carries (Delta's own id for the game), or nil if the name isn't one.
    /// It is the SHA-1 of the game file as Delta read it, which isn't always the same as PocketPlay's
    /// for the same game (a different dump of it), so it's matched with `remembered` as well.
    static func gameHash(inName name: String) -> String? {
        let range = NSRange(name.startIndex..., in: name)
        guard let match = syncedName.firstMatch(in: name, range: range) else { return nil }
        for group in [1, 2] {
            if let hash = Range(match.range(at: group), in: name) { return String(name[hash]).lowercased() }
        }
        return nil
    }

    private static let rememberedKey = "deltaImport.knownGames"

    /// The game (its SHA-1 here) the player said a Delta identifier is, from an earlier import.
    static func remembered(_ hash: String, defaults: UserDefaults = .standard) -> String? {
        (defaults.dictionary(forKey: rememberedKey) as? [String: String])?[hash]
    }

    static func remember(_ hash: String, as sha1: String, defaults: UserDefaults = .standard) {
        var known = defaults.dictionary(forKey: rememberedKey) as? [String: String] ?? [:]
        known[hash] = sha1
        defaults.set(known, forKey: rememberedKey)
    }

    /// Consoles whose saves can be this size, to help pick the game for a save with no name.
    static func platforms(forSize size: Int) -> [GamePlatform] {
        if size < 4096 { return [.gb, .gbc, .gba, .snes, .nds] }
        if size < 16_384 { return [.gb, .gbc, .gba, .nds] }
        if size <= 131_072 { return [.gb, .gbc, .gba, .snes, .nds] }
        return [.nds]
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
