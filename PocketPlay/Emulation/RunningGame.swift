// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// The game that's currently loaded. It outlives the play screen, so pressing
/// Home in the pause menu leaves the game paused in memory and the library can
/// offer to resume it exactly where it was.
@MainActor
final class RunningGame: ObservableObject {
    struct Current {
        let game: Game
        let session: EmulatorSession
        let states: SaveStateStore
        let platform: GamePlatform
    }

    @Published private(set) var current: Current?
    /// True while the game is paused behind the library.
    @Published private(set) var isSuspended = false
    /// Called after the player leaves a game (Home or close), once its save is on disk.
    var onLeftGame: (() -> Void)?

    /// Writes the open game's battery save to disk now, so sync sees what the
    /// player last saved in-game. Safe while paused or running.
    func flushSave() async {
        guard let session = current?.session, !session.isClosed else { return }
        await withCheckedContinuation { (done: CheckedContinuation<Void, Never>) in
            session.perform { core in
                _ = emu_flush_save(core)
                done.resume()
            }
        }
    }

    func adopt(_ current: Current) {
        self.current = current
        isSuspended = false
    }

    /// Back on screen after being suspended.
    func resume() {
        guard let current, isSuspended else { return }
        current.session.audio.start()
        isSuspended = false
    }

    /// Pauses the game and silences it, writing the resume slot first so
    /// nothing is lost if iOS closes the app while it waits.
    func suspend(completion: @escaping () -> Void) {
        guard let current else { return completion() }
        current.session.setPaused(true)
        current.states.save(slot: SaveStateStore.autoSlot, session: current.session) { [weak self] _ in
            current.session.perform { core in _ = emu_flush_save(core) }
            current.session.perform { _ in
                DispatchQueue.main.async {
                    current.session.audio.stop()
                    self?.isSuspended = true
                    completion()
                    self?.onLeftGame?()
                }
            }
        }
    }

    /// Closes the game as a normal exit does: resume slot written, then the core
    /// shut down (which also writes the battery save).
    func end(completion: @escaping () -> Void = {}) {
        guard let current else { return completion() }
        current.session.setPaused(true)
        current.states.save(slot: SaveStateStore.autoSlot, session: current.session) { [weak self] _ in
            DispatchQueue.main.async {
                // Shut the core down now (this writes the battery save), not when the
                // last reference to the session happens to go.
                current.session.close()
                OpenGames.shared.remove(saveURL: current.session.saveURL)
                if self?.current?.game.id == current.game.id { self?.current = nil }
                self?.isSuspended = false
                completion()
                self?.onLeftGame?()
            }
        }
    }

    /// Closes the game without writing a resume slot, e.g. when it's deleted.
    func discard(gameID: UUID) {
        guard let current, current.game.id == gameID else { return }
        current.session.close()
        OpenGames.shared.remove(saveURL: current.session.saveURL)
        self.current = nil
        isSuspended = false
    }
}
