// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import Foundation
import MediaPlayer

/// Settings for the soundtrack player (Settings › Audio and the player's own menu).
enum SoundtrackSettings {
    /// How long a track without a length of its own plays (GBS files have none).
    static let lengthKey = "music.defaultLength"
    static let fadeKey = "music.fade"
    /// Play the same track again and again, without fading.
    static let loopKey = "music.loopTrack"

    static var defaultLength: Double { (UserDefaults.standard.object(forKey: lengthKey) as? Double) ?? 150 }
    static var fade: Double { (UserDefaults.standard.object(forKey: fadeKey) as? Double) ?? 8 }
    static var loopTrack: Bool { UserDefaults.standard.bool(forKey: loopKey) }

    /// The track's length and fade: its own tags, else the defaults. Nil length: never ends.
    static func timing(of track: SoundtrackTrack, loop: Bool = loopTrack) -> (length: Double?, fade: Double) {
        if loop { return (nil, 0) }
        return (track.length ?? defaultLength, track.fade ?? fade)
    }

    /// The volume at `time` seconds into a track: full, then down to nothing over the fade.
    static func gain(at time: Double, length: Double?, fade: Double) -> Float {
        guard let length else { return 1 }
        if time >= length + fade { return 0 }
        if time <= length || fade <= 0 { return time > length ? 0 : 1 }
        return Float(1 - (time - length) / fade)
    }
}

/// Plays soundtracks, with the screen locked too: the lock screen and Control
/// Center show the track and take play, pause, next and previous.
@MainActor
final class SoundtrackPlayer: ObservableObject {
    static let shared = SoundtrackPlayer()

    @Published private(set) var soundtrack: Soundtrack?
    @Published private(set) var trackIndex = 0
    @Published private(set) var isPlaying = false
    /// Seconds into the track, updated a few times a second.
    @Published private(set) var elapsed: Double = 0
    @Published private(set) var error: String?

    var track: SoundtrackTrack? { soundtrack.flatMap { $0.tracks.indices.contains(trackIndex) ? $0.tracks[trackIndex] : nil } }

    private let audio = AudioOutput()
    private var worker: Thread?
    private let state = PlayerState()
    private var ticker: Timer?
    private var commandsSet = false

    func play(_ soundtrack: Soundtrack, track index: Int) {
        guard soundtrack.tracks.indices.contains(index) else { return }
        stopWorker()
        self.soundtrack = soundtrack
        trackIndex = index
        error = nil
        let track = soundtrack.tracks[index]
        let source: TrackSource
        do { source = try TrackSources.make(track) } catch {
            self.error = error.localizedDescription
            isPlaying = false
            updateNowPlaying()
            return
        }
        let timing = SoundtrackSettings.timing(of: track)
        state.begin(source: source, length: timing.length, fade: timing.fade)
        startAudio()
        audio.clearBuffer()
        isPlaying = true
        elapsed = 0
        let state = self.state, audio = self.audio
        let thread = Thread { Self.produce(state: state, audio: audio) }
        thread.name = "Soundtrack"
        thread.qualityOfService = .userInitiated
        worker = thread
        thread.start()
        ticker?.invalidate()
        ticker = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { [weak self] _ in
            Task { @MainActor in self?.tick() }
        }
        setUpRemoteCommands()
        updateNowPlaying()
    }

    func togglePlay() { isPlaying ? pause() : resume() }

    func pause() {
        guard soundtrack != nil else { return }
        state.setPaused(true)
        audio.clearBuffer()
        isPlaying = false
        updateNowPlaying()
    }

    func resume() {
        guard let soundtrack else { return }
        if worker == nil || state.finished { return play(soundtrack, track: trackIndex) }
        startAudio()
        state.setPaused(false)
        isPlaying = true
        updateNowPlaying()
    }

    func next() {
        guard let soundtrack else { return }
        let next = trackIndex + 1
        if next < soundtrack.tracks.count { play(soundtrack, track: next) } else { stop() }
    }

    /// Back to the start of the track, or the one before when just started.
    func previous() {
        guard let soundtrack else { return }
        play(soundtrack, track: elapsed < 3 && trackIndex > 0 ? trackIndex - 1 : trackIndex)
    }

    func stop() {
        stopWorker()
        ticker?.invalidate()
        ticker = nil
        isPlaying = false
        elapsed = 0
        soundtrack = nil
        audio.stop()
        audio.playsInBackground = false
        MPNowPlayingInfoCenter.default().nowPlayingInfo = nil
    }

    private func startAudio() {
        audio.playsInBackground = true
        audio.start()
        // Its own sound, not mixed: that's what gives it the lock screen's controls.
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .default, options: [])
        try? AVAudioSession.sharedInstance().setActive(true)
    }

    private func stopWorker() {
        state.stop()
        worker = nil
    }

    private func tick() {
        elapsed = state.elapsed
        if state.finished && isPlaying { next() }
    }

    /// The sound thread: keeps the output about a third of a second ahead.
    nonisolated private static func produce(state: PlayerState, audio: AudioOutput) {
        let block = 1024
        var buffer = [Int16](repeating: 0, count: block * 2)
        while let generation = state.generationIfRunning() {
            if state.isPaused || audio.bufferedFraction > 0.6 {
                Thread.sleep(forTimeInterval: 0.005)
                continue
            }
            buffer.withUnsafeMutableBufferPointer { out in
                guard state.render(into: out.baseAddress!, frames: block, generation: generation) else { return }
                audio.push(out.baseAddress!, frames: block)
            }
        }
    }

    // MARK: Lock screen

    private func updateNowPlaying() {
        guard let soundtrack, let track else { return }
        var info: [String: Any] = [
            MPMediaItemPropertyTitle: track.title,
            MPMediaItemPropertyAlbumTitle: soundtrack.title,
            MPMediaItemPropertyAlbumTrackNumber: track.number,
            MPNowPlayingInfoPropertyElapsedPlaybackTime: elapsed,
            MPNowPlayingInfoPropertyPlaybackRate: isPlaying ? 1.0 : 0.0,
        ]
        if let artist = soundtrack.artist { info[MPMediaItemPropertyArtist] = artist }
        if let length = SoundtrackSettings.timing(of: track).length {
            info[MPMediaItemPropertyPlaybackDuration] = length + (track.fade ?? SoundtrackSettings.fade)
        }
        MPNowPlayingInfoCenter.default().nowPlayingInfo = info
    }

    private func setUpRemoteCommands() {
        guard !commandsSet else { return }
        commandsSet = true
        let center = MPRemoteCommandCenter.shared()
        center.playCommand.addTarget { [weak self] _ in Task { @MainActor in self?.resume() }; return .success }
        center.pauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.pause() }; return .success }
        center.togglePlayPauseCommand.addTarget { [weak self] _ in Task { @MainActor in self?.togglePlay() }; return .success }
        center.nextTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.next() }; return .success }
        center.previousTrackCommand.addTarget { [weak self] _ in Task { @MainActor in self?.previous() }; return .success }
    }
}

/// What the sound thread and the screen share, behind a lock.
final class PlayerState: @unchecked Sendable {
    private let lock = NSLock()
    private var source: TrackSource?
    private var generation = 0
    private var running = false
    private var paused = false
    private var frames = 0
    private var length: Double?
    private var fade: Double = 0
    private var done = false

    func begin(source: TrackSource, length: Double?, fade: Double) {
        lock.lock(); defer { lock.unlock() }
        self.source = source
        self.length = length
        self.fade = fade
        generation += 1
        running = true
        paused = false
        frames = 0
        done = false
    }

    func stop() {
        lock.lock(); defer { lock.unlock() }
        running = false
        generation += 1
        source = nil
    }

    func setPaused(_ value: Bool) { lock.lock(); paused = value; lock.unlock() }
    var isPaused: Bool { lock.lock(); defer { lock.unlock() }; return paused }
    var finished: Bool { lock.lock(); defer { lock.unlock() }; return done }
    var elapsed: Double { lock.lock(); defer { lock.unlock() }; return Double(frames) / 48000 }

    /// The generation running now, or nil once stopped (the thread then ends).
    func generationIfRunning() -> Int? {
        lock.lock(); defer { lock.unlock() }
        return running ? generation : nil
    }

    /// One block of the track, faded out at its end. False once it has ended
    /// or another track has started.
    func render(into out: UnsafeMutablePointer<Int16>, frames count: Int, generation: Int) -> Bool {
        lock.lock(); defer { lock.unlock() }
        guard running, generation == self.generation, !done, let source else { return false }
        source.render(out, frames: count)
        let start = Double(frames) / 48000
        if length != nil {
            for i in 0..<count {
                let gain = SoundtrackSettings.gain(at: start + Double(i) / 48000, length: length, fade: fade)
                if gain < 1 {
                    out[i * 2] = Int16(Float(out[i * 2]) * gain)
                    out[i * 2 + 1] = Int16(Float(out[i * 2 + 1]) * gain)
                }
            }
            if let length, start + Double(count) / 48000 >= length + fade { done = true }
        }
        frames += count
        return true
    }
}
