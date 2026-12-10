// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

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
    static let speeds = [1, 2, 4]
    /// Above this the sound is switched off: at 8x it's a chirp, and the phone
    /// can't always run that fast, which would make it stutter.
    static let fastestWithSound = 4

    /// Game speed, one of `speeds`.
    @Published var speed = 1 {
        didSet {
            // 8x is gone (0.5.0): anything faster than the fastest step is that step.
            if speed > Self.speeds.last! { speed = Self.speeds.last!; return }
            // Battery Saver (Low Power Mode): no faster than 2x.
            let fastest = BatterySaver.maxSpeed(active: BatterySaver.isActiveNow)
            if speed > fastest { speed = fastest; return }
            if speed < 1 { speed = 1; return }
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

    /// Slow motion: half speed. The sound is off meanwhile (slowed, it's only noise).
    @Published var slowMotion = false {
        didSet {
            let slow = slowMotion
            if slow && speed > 1 { speed = 1 }
            speedLock.locked { slowMotionOn = slow }
            if !slow { perform { [weak self] _ in self?.audio.clearBuffer() } }
        }
    }

    /// The speed after this one: 1 → 2 → 4 → 1 (1 → 2 → 1 while Battery Saver holds it to 2x).
    static func nextSpeed(after speed: Int,
                          fastest: Int = BatterySaver.maxSpeed(active: BatterySaver.isActiveNow)) -> Int {
        let steps = speeds.filter { $0 <= fastest }
        let index = steps.firstIndex(of: speed) ?? (steps.count - 1)
        return steps[(index + 1) % steps.count]
    }

    /// The recent past, for rewind (Settings › Gameplay › Rewind); nil when off
    /// or for a console it's too heavy for.
    let rewind: RewindBuffer?
    private let rewindInterval: Int
    private var framesSinceSnapshot = 0
    private var rewindTick = 0
    private let snapshotQueue = DispatchQueue(label: "Rewind snapshots", qos: .utility)
    /// Published while rewinding, for the on-screen indicator.
    @Published private(set) var isRewinding = false

    /// A clip being recorded: given each frame shown and each bit of sound
    /// played, on the emulation thread.
    var recordingTap: ClipTap? {
        get { tapLock.locked { tap } }
        set { tapLock.locked { tap = newValue } }
    }
    private var tap: ClipTap?
    private let tapLock = NSLock()

    /// Set by LinkCable: runs this game and the one linked to it in place of a
    /// plain frame. Set it before `start()`.
    var linkedRun: (() -> Void)?

    /// Receives each finished frame on the main thread.
    var onFrame: ((VideoFrame) -> Void)?
    /// Tilt, rumble and microphone for the game's extra hardware (GameView sets it).
    var hardware: GameHardware? {
        didSet {
            runState.lock()
            let playing = running && !paused
            runState.unlock()
            hardware?.setActive(playing)
        }
    }

    /// The core. Use it only on the emulation thread (LinkCable runs a second, unstarted session's core there).
    let core: OpaquePointer
    private let fps: Double
    private var thread: Thread?
    /// Signalled by the emulation thread as it exits.
    private var threadExited: DispatchSemaphore?
    /// When the next frame is due. Emulation thread only.
    private var nextFrame = CACurrentMediaTime()
    private let commandLock = NSLock()
    private var pendingCommands: [(OpaquePointer) -> Void] = []
    private let speedLock = NSLock()
    private var speedMultiplier = 1
    private var slowMotionOn = false
    private let runState = NSCondition()
    private var running = false
    private var paused = false
    private var audioScratch = [Int16](repeating: 0, count: 4096 * 2)
    /// Frame memory to reuse, so a frame isn't a fresh allocation 60 times a
    /// second. Emulation thread only.
    private var framePool: [PixelBuffer] = []
    private static let framePoolSize = 4

    // Debug diagnostics, printed every 2 seconds by `logStats()`.
    private var statFrames = 0
    private var statAudioFrames = 0
    private var statKeys: UInt32 = 0
    private var statLast = CACurrentMediaTime()

    /// The battery save file the core has open.
    let saveURL: URL

    /// The core running this game (mGBA if SameBoy was asked for a GBA game).
    let emulationCore: EmulationCore

    init(game: Game, romURL: URL, saveURL: URL, core requested: EmulationCore = .mgba) throws {
        self.saveURL = saveURL
        self.game = game
        let messageLength = 256
        var message = [CChar](repeating: 0, count: messageLength)
        if game.platform == .nds {
            DSOnline.applyToNextGame()
            emu_set_ds_rumble_pak(HardwareSettings.isOn(HardwareSettings.rumbleKey))
        }
        if game.platform == .n3ds {
            emu_set_3ds_options(Self.n3dsDataFolder.path)
            emu_set_3ds_resolution(UInt32(BatterySaver.resolution(requested: DisplaySettings.resolution(),
                                                                  active: BatterySaver.isActiveNow)))
        }
        guard let core = emu_create_with_core(requested.kind, romURL.path, saveURL.path,
                                              EmulationCore.bootROMFolder?.path,
                                              UInt32(AudioOutput.defaultSampleRate),
                                              &message, messageLength) else {
            throw SessionError.failedToLoad(String(cString: message))
        }
        self.core = core
        self.emulationCore = EmulationCore(kind: emu_core_kind(core))
        self.fps = emu_frames_per_second(core)
        if RewindSetting.isEnabled, let plan = RewindBuffer.plan(for: game.platform) {
            rewind = RewindBuffer(capacity: plan.capacity, memoryLimit: plan.memory)
            rewindInterval = plan.interval
        } else {
            rewind = nil
            rewindInterval = 0
        }
        Self.live.locked { $0.add(self) }
    }

    deinit {
        close()
    }

    // MARK: Closing

    /// Every session whose core is still open. Weak, so it never keeps one alive.
    private static let live = Locked(NSHashTable<EmulatorSession>.weakObjects())
    private let closeLock = NSLock()
    private var closed = false

    /// True once `close()` has shut the core down.
    var isClosed: Bool { closeLock.locked { closed } }

    /// Stops the game and shuts its core down now, writing the battery save, rather
    /// than when the last reference to the session goes. The DS, 3DS and SNES cores
    /// run one game at a time, so a closed game must let go of its core straight away:
    /// anything still holding the session (a view on its way out, a callback) would
    /// otherwise keep the console "already running". Safe to call more than once.
    func close() {
        hardware?.stop()
        stop()
        let destroy: Bool = closeLock.locked {
            defer { closed = true }
            return !closed
        }
        guard destroy else { return }
        emu_destroy(core)
        Self.live.locked { $0.remove(self) }
    }

    /// Closes every open session but `keeping`. Opening a game calls this first, so a
    /// session nothing plays any more can't block the next one.
    static func closeAll(except keeping: EmulatorSession? = nil) {
        let open = live.locked { $0.allObjects }
        for session in open where session !== keeping { session.close() }
    }

    /// How many sessions still have a core open (for tests).
    static var openCount: Int { live.locked { $0.allObjects.filter { !$0.isClosed }.count } }

    /// The 3DS's emulated SD card and system data, shared by all 3DS games.
    /// Each game's own save is also kept as one file beside the other systems'
    /// saves (the core packs it there), so backups and sync treat it the same.
    static var n3dsDataFolder: URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return base.appendingPathComponent("3DS", isDirectory: true)
    }

    var videoSize: CGSize {
        var width: UInt32 = 0, height: UInt32 = 0
        closeLock.lock(); defer { closeLock.unlock() }
        guard !closed else { return .zero }
        emu_video_size(core, &width, &height)
        return CGSize(width: Int(width), height: Int(height))
    }

    // MARK: Lifecycle

    func start() {
        runState.lock()
        guard !running, !isClosed else { runState.unlock(); return }
        running = true
        runState.unlock()

        startedAt = CACurrentMediaTime()
        audio.start()
        // The thread holds the session only for one frame at a time, so a
        // session that's dropped without `stop()` ends its thread instead of
        // keeping itself (and the core) alive forever.
        let exited = DispatchSemaphore(value: 0)
        threadExited = exited
        nextFrame = CACurrentMediaTime()
        let thread = Thread { [weak self] in
            while let session = self, session.step() {}
            exited.signal()
        }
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
        // Wait for the loop to exit so no frame runs after this returns, unless
        // this is the emulation thread itself (the session's last owner let
        // go of it there): it stops by itself after this frame.
        if let thread, thread != Thread.current { threadExited?.wait() }
        threadExited = nil
        thread = nil
        audio.stop()
    }

    func setPaused(_ value: Bool) {
        runState.lock()
        paused = value
        runState.broadcast()
        runState.unlock()
        input.clear()
        hardware?.setActive(!value)
        DispatchQueue.main.async { self.isPaused = value }
    }

    /// Runs `work` on the emulation thread between frames.
    /// Once the game is closed there's no core: the work is dropped.
    func perform(_ work: @escaping (OpaquePointer) -> Void) {
        guard !isClosed else { return }
        commandLock.lock()
        pendingCommands.append(work)
        commandLock.unlock()
        runState.lock(); runState.broadcast(); runState.unlock()
    }

    func reset() { perform { emu_reset($0) } }

    // MARK: Frame loop

    /// Runs one frame (or waits a while when paused). Returns false once stopped.
    private func step() -> Bool {
        let frameInterval = 1.0 / fps
        do {
            runState.lock()
            while running && paused && !hasCommands {
                // Wakes now and then so the thread lets go of the session between waits.
                if !runState.wait(until: Date(timeIntervalSinceNow: 0.5)) {
                    runState.unlock()
                    return true
                }
            }
            let keepRunning = running
            let isPaused = paused
            runState.unlock()
            guard keepRunning else { return false }

            drainCommands()
            if isPaused {
                nextFrame = CACurrentMediaTime()
                return true
            }

            if let rewind, input.isRewinding {
                stepBack(rewind)
                nextFrame += frameInterval
                let now = CACurrentMediaTime()
                if nextFrame > now { Thread.sleep(forTimeInterval: nextFrame - now) } else { nextFrame = now }
                return true
            }
            if isRewindingNow {
                isRewindingNow = false
                DispatchQueue.main.async { self.isRewinding = false }
            }
            let (multiplier, slow) = speedLock.locked { (speedMultiplier, slowMotionOn) }
            let keys = input.currentMask
            emu_set_keys(core, keys)
            let stick = input.analog
            emu_set_analog(core, stick.x, stick.y)
            if let touch = input.touchPoint {
                emu_touch(core, Int32(touch.x), Int32(touch.y))
            } else {
                emu_release_touch(core)
            }
            hardware?.frame(core)
            statKeys |= keys
            statFrames += multiplier
            let withSound = multiplier <= Self.fastestWithSound && !slow
            for _ in 0..<multiplier {
                if let linkedRun { linkedRun() } else { emu_run_frame(core) }
                // At N times speed the core makes 1/N-rate audio per frame (see emu_set_speed),
                // so keeping every sample gives a continuous real-time stream.
                if withSound { pumpAudio() } else { discardAudio() }
            }
            publishFrame()
            logStats()
            takeSnapshotIfDue(frames: multiplier)

            // Pace to the console's frame rate, nudged by how full the audio buffer is
            // (when there's sound to keep fed).
            // 0.08 per second off target: 60 ms short runs about half a percent faster.
            let adjust = withSound ? min(max(audio.bufferError * 0.08, -0.02), 0.02) : 0
            nextFrame += frameInterval * (1 + adjust) * (slow ? 2 : 1)
            let now = CACurrentMediaTime()
            if nextFrame > now {
                Thread.sleep(forTimeInterval: nextFrame - now)
            } else if now - nextFrame > 0.25 {
                nextFrame = now // We fell far behind (e.g. app was busy); don't try to catch up.
            }
        }
        return true
    }

    // MARK: Rewind

    /// Set on the emulation thread while rewinding.
    private var isRewindingNow = false

    /// Every `rewindInterval` frames, a snapshot, compressed off this thread.
    private func takeSnapshotIfDue(frames: Int) {
        guard let rewind else { return }
        framesSinceSnapshot += frames
        guard framesSinceSnapshot >= rewindInterval else { return }
        framesSinceSnapshot = 0
        var size = 0
        guard let raw = emu_save_state_to_memory(core, &size) else { return }
        let state = Data(bytesNoCopy: raw, count: size, deallocator: .free)
        snapshotQueue.async { rewind.push(state) }
    }

    /// One step of rewinding: every other frame, back to the previous snapshot,
    /// shown by running a frame from it (silently). About 15 snapshots a second.
    private func stepBack(_ rewind: RewindBuffer) {
        if !isRewindingNow {
            isRewindingNow = true
            rewindTick = 0
            DispatchQueue.main.async { self.isRewinding = true }
        }
        drainCommands()
        rewindTick += 1
        guard rewindTick % 2 == 0 else { return }
        snapshotQueue.sync {}   // a snapshot still being compressed comes first
        guard let state = rewind.pop() else { return }
        let loaded = state.withUnsafeBytes { bytes in
            emu_load_state_from_memory(core, bytes.bindMemory(to: UInt8.self).baseAddress, state.count)
        }
        guard loaded else { return }
        emu_set_keys(core, 0)
        emu_run_frame(core)
        discardAudio()
        publishFrame()
        framesSinceSnapshot = 0
        audio.clearBuffer()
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
                if let tap = recordingTap { tap.audio(buffer.baseAddress!, Int(frames)) }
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

    /// When `start()` ran, for the launch timing log.
    private(set) var startedAt: CFTimeInterval = 0
    private var loggedLaunch = false

    private func publishFrame() {
        guard let frame = makeFrame() else { return }
        if let tap = recordingTap { tap.video(frame) }
        #if DEBUG
        if !loggedLaunch {
            loggedLaunch = true
            print(String(format: "[PocketPlay] launch: first frame %.0f ms after start", (CACurrentMediaTime() - startedAt) * 1000))
            let audio = self.audio, started = startedAt
            DispatchQueue.main.asyncAfter(deadline: .now() + 1) {
                let first = audio.firstSoundAt
                print(first > 0 ? String(format: "[PocketPlay] launch: first sound %.0f ms after start", (first - started) * 1000)
                                : "[PocketPlay] launch: no sound yet after 1 s")
            }
        }
        #endif
        DispatchQueue.main.async { [weak self] in self?.onFrame?(frame) }
    }

    /// Copies the core's current screen. Call only on the emulation thread (inside `perform`).
    func makeFrame() -> VideoFrame? {
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(core, &width, &height)
        guard width > 0, height > 0, let pixels = emu_framebuffer(core) else { return nil }
        let stride = emu_video_stride(core)
        let rowBytes = Int(width) * 4
        let buffer = frameBuffer(count: rowBytes * Int(height))
        if stride == Int(width) {   // stride is in pixels: rows are already packed
            buffer.bytes.copyMemory(from: UnsafeRawPointer(pixels), byteCount: buffer.count)
        } else {
            for row in 0..<Int(height) {
                (buffer.bytes + row * rowBytes).copyMemory(from: UnsafeRawPointer(pixels + row * stride),
                                                           byteCount: rowBytes)
            }
        }
        return VideoFrame(width: Int(width), height: Int(height), buffer: buffer)
    }

    /// A buffer of `count` bytes that nothing else holds: a free one from the
    /// pool, or a new one.
    private func frameBuffer(count: Int) -> PixelBuffer {
        if framePool.first?.count != count { framePool.removeAll() }   // a new screen size
        for index in framePool.indices where isKnownUniquelyReferenced(&framePool[index]) {
            return framePool[index]
        }
        let buffer = PixelBuffer(count: count)
        if framePool.count < Self.framePoolSize { framePool.append(buffer) }
        return buffer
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

/// A value only touched under its own lock.
private final class Locked<Value> {
    private let lock = NSLock()
    private var value: Value
    init(_ value: Value) { self.value = value }
    func locked<T>(_ body: (inout Value) -> T) -> T {
        lock.lock(); defer { lock.unlock() }
        return body(&value)
    }
}
