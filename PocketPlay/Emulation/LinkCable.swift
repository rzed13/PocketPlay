// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// Two Game Boy Advance games on this device joined by a link cable, for
/// trading and battles between two of your own saves. Player 1's session runs
/// the emulation thread; player 2's is never started on its own: each frame
/// runs both, in step, through EmuLink (mGBA's lockstep).
final class LinkCable: ObservableObject {
    enum LinkError: LocalizedError {
        case notLinkable
        var errorDescription: String? { "Both games need to be Game Boy Advance games." }
    }

    let players: [EmulatorSession]
    /// Whose game the touch controls, the controller and the sound follow (0 or 1).
    @Published var active = 0 { didSet { applySound() } }

    private let link: OpaquePointer
    private var closed = false
    private let saves: [URL]

    /// Where player 2 keeps its save when both players play the same game:
    /// Files › PocketPlay › Link Cable, so player 1's save is never touched.
    @MainActor
    static func secondSaveURL(for game: Game, in library: GameLibrary) -> URL {
        let folder = library.documents.appendingPathComponent("Link Cable", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent(library.baseName(game) + " (Player 2).sav")
    }

    /// The games' files: each with its own patches, and player 2 on a save of
    /// its own when it's the same game.
    @MainActor
    static func files(for games: (Game, Game), in library: GameLibrary) -> [(rom: URL, save: URL)] {
        [games.0, games.1].enumerated().map { index, game in
            var files: (rom: URL, save: URL) = (try? library.launchFiles(for: game)) ?? (library.romURL(for: game), library.saveURL(for: game))
            let sameGame = games.0.id == games.1.id || (games.0.sha1 != nil && games.0.sha1 == games.1.sha1)
            if index == 1 && sameGame {
                files.save = secondSaveURL(for: game, in: library)
            }
            return files
        }
    }

    init(first: (game: Game, rom: URL, save: URL), second: (game: Game, rom: URL, save: URL)) throws {
        let one = try EmulatorSession(game: first.game, romURL: first.rom, saveURL: first.save, core: .mgba)
        let two = try EmulatorSession(game: second.game, romURL: second.rom, saveURL: second.save, core: .mgba)
        guard let link = emu_link_create(one.core, two.core) else {
            one.close(); two.close()
            throw LinkError.notLinkable
        }
        self.link = link
        players = [one, two]
        // Sync leaves an open game's save alone.
        saves = [first.save, second.save]
        saves.forEach { OpenGames.shared.insert(saveURL: $0) }
        let guest = two
        var scratch = [Int16](repeating: 0, count: 8192)
        // On player 1's emulation thread, in place of each of its frames.
        one.linkedRun = { [link] in
            emu_set_keys(guest.core, guest.input.currentMask)
            emu_link_run_frame(link)
            scratch.withUnsafeMutableBufferPointer { buffer in
                while case let frames = emu_read_audio(guest.core, buffer.baseAddress, buffer.count / 2), frames > 0 {
                    guest.audio.push(buffer.baseAddress!, frames: Int(frames))
                }
            }
            if let frame = guest.makeFrame() {
                DispatchQueue.main.async { guest.onFrame?(frame) }
            }
        }
        applySound()
    }

    deinit { close() }

    func start() {
        players[1].audio.start()
        players[0].start()
    }

    func setPaused(_ paused: Bool) {
        players[0].setPaused(paused)
        players[1].input.clear()
    }

    /// Writes both battery saves now (leaving the app, for instance).
    func flushSaves() {
        let guest = players[1]
        players[0].perform { core in
            _ = emu_flush_save(core)
            _ = emu_flush_save(guest.core)
        }
    }

    /// Unplugs the cable and closes both games, writing their saves.
    func close() {
        guard !closed else { return }
        closed = true
        players[0].stop()
        players[1].audio.stop()
        // Both games have stopped: write their battery saves before anything closes.
        players.forEach { _ = emu_flush_save($0.core) }
        emu_link_destroy(link)
        players[0].linkedRun = nil
        players.forEach { $0.close() }
        saves.forEach { OpenGames.shared.remove(saveURL: $0) }
    }

    private func applySound() {
        for (index, player) in players.enumerated() { player.audio.isMuted = index != active }
    }
}
