// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// Two games on this device joined by a link cable, for trading and battles
/// between two of your own saves: two Game Boy Advance games, or two Game Boy
/// and Game Boy Color games. Player 1's session runs the emulation thread;
/// player 2's is never started on its own: each frame runs both. GBA games
/// are held in step by EmuLink (mGBA's lockstep); Game Boy games by
/// PocketPlay's own link (EmuNetLink), here with the shortest cable, one frame.
final class LinkCable: ObservableObject {
    enum LinkError: LocalizedError {
        case notLinkable
        var errorDescription: String? {
            "Both games need to be Game Boy Advance games, or both Game Boy or Game Boy Color games."
        }
    }

    /// Which games can be linked: GBA with GBA, and the Game Boy family together.
    enum Family: Equatable {
        case gameBoy, gba
        init?(_ platform: GamePlatform) {
            switch platform {
            case .gb, .gbc: self = .gameBoy
            case .gba: self = .gba
            default: return nil
            }
        }
    }

    static func canLink(_ a: Game, _ b: Game) -> Bool {
        guard let family = Family(a.platform) else { return false }
        return Family(b.platform) == family
    }

    let players: [EmulatorSession]
    /// Whose game the touch controls, the controller and the sound follow (0 or 1).
    @Published var active = 0 { didSet { applySound() } }

    /// The GBA cable (EmuLink), or the Game Boy one: a link per player.
    private let link: OpaquePointer?
    private let gameBoyLinks: [OpaquePointer]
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
        guard Self.canLink(first.game, second.game) else { throw LinkError.notLinkable }
        // mGBA runs both (it has the link port; SameBoy's isn't wired up here).
        let one = try EmulatorSession(game: first.game, romURL: first.rom, saveURL: first.save, core: .mgba)
        let two = try EmulatorSession(game: second.game, romURL: second.rom, saveURL: second.save, core: .mgba)
        if Family(first.game.platform) == .gba {
            guard let link = emu_link_create(one.core, two.core) else {
                one.close(); two.close()
                throw LinkError.notLinkable
            }
            self.link = link
            gameBoyLinks = []
        } else {
            guard let a = emu_netlink_create(one.core, 0, 1) else { one.close(); two.close(); throw LinkError.notLinkable }
            guard let b = emu_netlink_create(two.core, 1, 1) else {
                emu_netlink_destroy(a); one.close(); two.close()
                throw LinkError.notLinkable
            }
            link = nil
            gameBoyLinks = [a, b]
        }
        players = [one, two]
        // Sync leaves an open game's save alone.
        saves = [first.save, second.save]
        saves.forEach { OpenGames.shared.insert(saveURL: $0) }
        let guest = two
        var scratch = [Int16](repeating: 0, count: 8192)
        // On player 1's emulation thread, in place of each of its frames.
        let runBoth: () -> Void
        if let link {
            runBoth = { emu_link_run_frame(link) }
        } else {
            // Each game's frame, then its packet straight to the other.
            let links = gameBoyLinks
            var packet = [UInt8](repeating: 0, count: Int(EMU_NET_LINK_MAX_PACKET))
            runBoth = {
                packet.withUnsafeMutableBufferPointer { buffer in
                    for side in 0..<2 where emu_netlink_ready(links[side]) {
                        let length = emu_netlink_run_frame(links[side], buffer.baseAddress, buffer.count)
                        _ = emu_netlink_receive(links[1 - side], buffer.baseAddress, length)
                    }
                }
            }
        }
        one.linkedRun = {
            emu_set_keys(guest.core, guest.input.currentMask)
            runBoth()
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
        if let link { emu_link_destroy(link) }
        gameBoyLinks.forEach { emu_netlink_destroy($0) }
        players[0].linkedRun = nil
        players.forEach { $0.close() }
        saves.forEach { OpenGames.shared.remove(saveURL: $0) }
    }

    private func applySound() {
        for (index, player) in players.enumerated() { player.audio.isMuted = index != active }
    }
}
