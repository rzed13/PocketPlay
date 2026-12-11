// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// A save found in what the player picked, waiting to be checked before it's imported.
struct DeltaCandidate: Identifiable, Equatable {
    let id = UUID()
    /// A copy in the import's scratch folder (a .dsv already reduced to its raw save).
    let file: URL
    /// The name it had (a GameSave-… name is a hash, so the game's title is shown instead).
    let name: String
    let size: Int
    let modified: Date?
    /// The game it goes to (its SHA-1), if one was found or the player chose one.
    var gameID: String?
    var selected: Bool
    var note: String?
    /// Named by Delta's id for the game, so the name says nothing.
    var isHashName: Bool { DeltaSave.gameHash(inName: name) != nil }
}

/// Settings › Import from Delta: reads what was picked into a list the player can check,
/// then imports what they leave ticked.
@MainActor
final class DeltaImportModel: ObservableObject {
    @Published private(set) var candidates: [DeltaCandidate] = []
    @Published private(set) var skipped: [String] = []
    @Published private(set) var scanning = false
    @Published private(set) var importing = false
    /// What the last import did, kept on screen until the next one (or leaving the page).
    @Published var result: ImportSummary?
    private var scratch: URL?

    var readyCount: Int { candidates.filter { $0.selected && $0.gameID != nil }.count }

    /// Reads the picked files, folders and archives. Files in iCloud are downloaded first.
    func scan(_ urls: [URL], library: GameLibrary) {
        discard()
        result = nil
        let folder = library.incomingFolder.appendingPathComponent("Delta-\(UUID().uuidString)", isDirectory: true)
        scratch = folder
        scanning = true
        Task { [weak self] in
            let found = await Task.detached(priority: .userInitiated) { Self.read(urls, into: folder) }.value
            guard let self else { return }
            self.scanning = false
            self.skipped = found.skipped
            // Nothing to tick: say why, rather than showing nothing.
            if found.files.isEmpty { self.result = ImportSummary(skipped: found.skipped) }
            self.candidates = Self.checked(found.files.map { file in
                DeltaCandidate(file: file.url, name: file.name, size: file.size, modified: file.modified, gameID: nil, selected: false)
            }.map { candidate in
                var candidate = candidate
                if let game = library.deltaMatch(candidate.file, name: candidate.name), let sha1 = game.sha1 {
                    candidate.gameID = sha1
                    candidate.selected = true
                }
                return candidate
            })
        }
    }

    private struct Found { var files: [(url: URL, name: String, size: Int, modified: Date?)] = []; var skipped: [String] = [] }

    /// File work only, off the main thread.
    private nonisolated static func read(_ urls: [URL], into folder: URL) -> Found {
        var found = Found()
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        for url in urls {
            let accessing = url.startAccessingSecurityScopedResource()
            defer { if accessing { url.stopAccessingSecurityScopedResource() } }
            GameFileFinder.walk(url, scratch: folder, skip: { found.skipped.append($0) }) { file, name in
                guard DeltaSave.isSaveFile(name) else {
                    found.skipped.append("\(name): a game, not a save. Add games with + in the library")
                    return
                }
                let holder = folder.appendingPathComponent(UUID().uuidString, isDirectory: true)
                do {
                    try fm.createDirectory(at: holder, withIntermediateDirectories: true)
                    let modified = (try? file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? nil
                    // Read through a file coordinator: that is what downloads a file still in iCloud.
                    var data: Data?
                    var failure: Error?
                    var coordinationError: NSError?
                    NSFileCoordinator().coordinate(readingItemAt: file, options: [], error: &coordinationError) { readable in
                        do { data = try Data(contentsOf: readable) } catch { failure = error }
                    }
                    guard let bytes = data else {
                        found.skipped.append("\(name): \((failure ?? coordinationError)?.localizedDescription ?? "couldn't be read")")
                        return
                    }
                    let isDsv = (name as NSString).pathExtension.lowercased() == "dsv"
                    let raw = isDsv ? DeltaSave.rawSave(from: bytes) : bytes
                    guard !raw.isEmpty else {
                        found.skipped.append("\(name): the save is empty")
                        return
                    }
                    let shownName = isDsv ? (name as NSString).deletingPathExtension + ".sav" : name
                    let copy = holder.appendingPathComponent(shownName)
                    try raw.write(to: copy)
                    found.files.append((copy, shownName, raw.count, modified))
                } catch {
                    found.skipped.append("\(name): \(error.localizedDescription)")
                }
            }
        }
        return found
    }

    /// Two saves for one game (an export and a synced copy, say): only the newest stays ticked.
    private static func checked(_ list: [DeltaCandidate]) -> [DeltaCandidate] {
        var list = list
        let byGame = Dictionary(grouping: list.indices.filter { list[$0].gameID != nil }, by: { list[$0].gameID! })
        for (_, indexes) in byGame where indexes.count > 1 {
            let newest = indexes.max { (list[$0].modified ?? .distantPast) < (list[$1].modified ?? .distantPast) }!
            for index in indexes where index != newest {
                list[index].selected = false
                list[index].note = "Another save for this game is newer."
            }
        }
        return list
    }

    func setGame(_ sha1: String?, for id: UUID) {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[index].gameID = sha1
        candidates[index].selected = sha1 != nil
        candidates[index].note = nil
        candidates = Self.checked(candidates)
    }

    func setSelected(_ selected: Bool, for id: UUID) {
        guard let index = candidates.firstIndex(where: { $0.id == id }) else { return }
        candidates[index].selected = selected && candidates[index].gameID != nil
    }

    /// Imports the ticked saves. A game with a save already is asked about, never overwritten.
    func importSelected(into library: GameLibrary) {
        importing = true
        var result = ImportSummary()
        result.skipped = skipped
        for candidate in candidates where candidate.selected {
            guard let sha1 = candidate.gameID, let game = library.game(sha1: sha1) else { continue }
            library.give(candidate.file, name: candidate.name, to: game, into: &result)
            // Delta's id for this game is now known: the next import knows it too.
            if let hash = DeltaSave.gameHash(inName: candidate.name), hash != sha1 { DeltaSave.remember(hash, as: sha1) }
            library.removeLeftoverCopies(of: candidate.file)
        }
        library.refreshFilesFolder()
        importing = false
        discard()
        self.result = result
    }

    /// Forgets the list and deletes the scratch copies.
    func discard() {
        if let scratch { try? FileManager.default.removeItem(at: scratch) }
        scratch = nil
        candidates = []
        skipped = []
    }
}
