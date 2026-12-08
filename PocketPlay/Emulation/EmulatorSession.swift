// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import EmuCore
import Foundation
import QuartzCore

/// Runs one game. The core lives on a dedicated thread; every call into
/// EmuCore happens there. The UI talks to it through `perform` and the
/// published properties.
final class EmulatorSession: ObservableObject {
    enum SessionError: LocalizedError {
        case failedToLoad(String)
        var errorDescription: String? {
            switch self { case .failedToLoad(let message): return message }
        }
    }

    let game: Game
    let input = InputState()
    let audio = AudioOutput()

    @Published private(set) var isPaused = false
    /// Fast-forward steps, in the order the menu cycles through them (1 = normal speed).
    static let speeds = [1, 2, 4, 8]
    /// Above this the sound is switched off: at 8x it's a chirp, and the phone
    /// can't always run that fast, which would make it stutter.
    static let fastestWithSound = 4

    /// Game speed, one of `speeds`.
    @Published var speed = 1 {
        didSet {
            let multiplier = speed
            // Change the audio rate between frames, then the frame count, so
            // the two always match; drop buffered audio to avoid a latency jump.
            perform { [weak self] core in
                emu_set_speed(core, UInt32(multiplier))
                self?.audio.clearBuffer()
                self?.speedLock.locked { self?.speedMultiplier = multiplier }
            }
        }
    }

    var fastForward: Bool { speed > 1 }

    /// The speed after this one: 1 → 2 → 4 → 8 → 1.
    static func nextSpeed(after speed: Int) -> Int {
        let index = speeds.firstIndex(of: speed) ?? 0
        return speeds[(index + 1) % speeds.count]
    }

    /// Receives each finished frame on the main thread.
    var onFrame: ((VideoFrame) -> Void)?

    private let core: OpaquePointer
    private let fps: Double
    private var thread: Thread?
    private let commandLock = NSLock()
    private var pendingCommands: [(OpaquePointer) -> Void] = []
    private let speedLock = NSLock()
    private var speedMultiplier = 1
    private let runState = NSCondition()
    private var running = false
    private var paused = false
    private var audioScratch = [Int16](repeating: 0, count: 4096 * 2)

    // Debug diagnostics, printed every 2 seconds by `logStats()`.
    private var statFrames = 0
    private var statAudioFrames = 0
    private var statKeys: UInt32 = 0
    private var statLast = CACurrentMediaTime()

    /// Original Game Boy colours in use, and the watch for a new choice in Settings.
    private var palette = GBPalette.auto
    private var paletteObserver: NSObjectProtocol?

    /// The battery save file the core has open.
    let saveURL: URL

    /// The core running this game (mGBA if SameBoy was asked for a GBA game).
    let emulationCore: EmulationCore

    init(game: Game, romURL: URL, saveURL: URL, core requested: EmulationCore = .mgba) throws {
        self.saveURL = saveURL
        self.game = game
        let messageLength = 256
        var message = [CChar](repeating: 0, count: messageLength)
        GBPalette.prepareForNewCore()
        guard let core = emu_create_with_core(requested.kind, romURL.path, saveURL.path,
                                              EmulationCore.bootROMFolder?.path,
                                              UInt32(AudioOutput.defaultSampleRate),
                                              &message, messageLength) else {
            throw SessionError.failedToLoad(String(cString: message))
        }
        self.core = core
        self.emulationCore = EmulationCore(kind: emu_core_kind(core))
        self.fps = emu_frames_per_second(core)
        palette = GBPalette.current
        palette.apply(to: core)
        // A palette chosen in Settings shows on the next frame.
        paletteObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self, GBPalette.current != self.palette else { return }
            let palette = GBPalette.current
            self.palette = palette
            self.perform { palette.apply(to: $0) }
        }
    }

    deinit {
        if let paletteObserver { NotificationCenter.default.removeObserver(paletteObserver) }
        stop()
        emu_destroy(core)
    }

    var videoSize: CGSize {
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(core, &width, &height)
        return CGSize(width: Int(width), height: Int(height))
    }

    // MARK: Lifecycle

    func start() {
        runState.lock()
        guard !running else { runState.unlock(); return }
        running = true
        runState.unlock()

        audio.start()
        let thread = Thread { [weak self] in self?.runLoop() }
        thread.name = "Emulation"
        thread.qualityOfService = .userInteractive
        self.thread = thread
        thread.start()
    }

    func stop() {
        runState.lock()
        running = false
        runState.broadcast()
        runState.unlock()
        // Wait for the loop to exit so no frame runs after this returns.
        while thread?.isFinished == false { usleep(1000) }
        thread = nil
        audio.stop()
    }

    func setPaused(_ value: Bool) {
        runState.lock()
        paused = value
        runState.broadcast()
        runState.unlock()
        input.clear()
        DispatchQueue.main.async { self.isPaused = value }
    }

    /// Runs `work` on the emulation thread between frames.
    func perform(_ work: @escaping (OpaquePointer) -> Void) {
        commandLock.lock()
        pendingCommands.append(work)
        commandLock.unlock()
        runState.lock(); runState.broadcast(); runState.unlock()
    }

    func reset() { perform { emu_reset($0) } }

    // MARK: Frame loop

    private func runLoop() {
        let frameInterval = 1.0 / fps
        var nextFrame = CACurrentMediaTime()

        while true {
            runState.lock()
            while running && paused && !hasCommands {
                runState.wait()
            }
            let keepRunning = running
            let isPaused = paused
            runState.unlock()
            guard keepRunning else { break }

            drainCommands()
            if isPaused {
                nextFrame = CACurrentMediaTime()
                continue
            }

            let multiplier = speedLock.locked { speedMultiplier }
            let keys = input.currentMask
            emu_set_keys(core, keys)
            statKeys |= keys
            statFrames += multiplier
            let withSound = multiplier <= Self.fastestWithSound
            for _ in 0..<multiplier {
                emu_run_frame(core)
                // At N times speed the core makes 1/N-rate audio per frame (see emu_set_speed),
                // so keeping every sample gives a continuous real-time stream.
                if withSound { pumpAudio() } else { discardAudio() }
            }
            publishFrame()
            logStats()

            // Pace to the console's frame rate, nudged by how full the audio buffer is
            // (when there's sound to keep fed).
            // 0.08 per second off target: 60 ms short runs about half a percent faster.
            let adjust = withSound ? min(max(audio.bufferError * 0.08, -0.02), 0.02) : 0
            nextFrame += frameInterval * (1 + adjust)
            let now = CACurrentMediaTime()
            if nextFrame > now {
                Thread.sleep(forTimeInterval: nextFrame - now)
            } else if now - nextFrame > 0.25 {
                nextFrame = now // We fell far behind (e.g. app was busy); don't try to catch up.
            }
        }
    }

    private var hasCommands: Bool {
        commandLock.lock(); defer { commandLock.unlock() }
        return !pendingCommands.isEmpty
    }

    private func drainCommands() {
        commandLock.lock()
        let commands = pendingCommands
        pendingCommands.removeAll()
        commandLock.unlock()
        commands.forEach { $0(core) }
    }

    private func pumpAudio() {
        audioScratch.withUnsafeMutableBufferPointer { buffer in
            let frames = emu_read_audio(core, buffer.baseAddress, buffer.count / 2)
            if frames > 0 {
                audio.push(buffer.baseAddress!, frames: Int(frames))
                statAudioFrames += Int(frames)
            }
        }
    }

    /// Reads and drops the core's audio, so its buffer doesn't fill up while silent.
    private func discardAudio() {
        audioScratch.withUnsafeMutableBufferPointer { buffer in
            while emu_read_audio(core, buffer.baseAddress, buffer.count / 2) > 0 {}
        }
    }

    private func logStats() {
        #if DEBUG
        let now = CACurrentMediaTime()
        let elapsed = now - statLast
        guard elapsed >= 2 else { return }
        print(String(format: "[PocketPlay] fps=%.1f audio=%.0f samples/s buffer=%.0f%% engine=%@ keysSeen=0x%03X",
                     Double(statFrames) / elapsed, Double(statAudioFrames) / elapsed,
                     audio.bufferedFraction * 100, audio.isEngineRunning ? "on" : "OFF", statKeys))
        statFrames = 0
        statAudioFrames = 0
        statKeys = 0
        statLast = now
        #endif
    }

    private func publishFrame() {
        guard let frame = makeFrame() else { return }
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }

    /// Copies the core's current screen. Call only on the emulation thread (inside `perform`).
    func makeFrame() -> VideoFrame? {
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(core, &width, &height)
        guard width > 0, height > 0, let pixels = emu_framebuffer(core) else { return nil }
        let stride = emu_video_stride(core)
        let rowBytes = Int(width) * 4
        var data = Data(count: rowBytes * Int(height))
        data.withUnsafeMutableBytes { dest in
            for row in 0..<Int(height) {
                let src = UnsafeRawPointer(pixels + row * stride)
                (dest.baseAddress! + row * rowBytes).copyMemory(from: src, byteCount: rowBytes)
            }
        }
        return VideoFrame(width: Int(width), height: Int(height), pixels: data)
    }

    /// The raw screen, without display shaders, for screenshots and state
    /// thumbnails. Call only on the emulation thread (inside `perform`).
    func makeImage() -> CGImage? {
        makeFrame()?.cgImage
    }
}

private extension NSLock {
    func locked<T>(_ body: () -> T) -> T {
        lock(); defer { unlock() }
        return body()
    }
}
