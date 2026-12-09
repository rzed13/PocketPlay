// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVFoundation
import UIKit
import os

/// Plays the core's stereo int16 samples through AVAudioEngine.
/// The emulation thread pushes samples; the audio thread pulls them.
///
/// The game always makes 48 kHz sound; the engine's mixer converts it to
/// whatever the speaker, headphones or AirPlay device runs at. When the output
/// changes (AirPlay picked, headphones unplugged) the engine is rebuilt for the
/// new device, and the amount of sound kept ready grows for outputs that ask
/// for it in big chunks, like AirPlay, so they never run dry.
final class AudioOutput {
    static let defaultSampleRate: Double = 48_000
    let sampleRate: Double

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let ring: SampleRing
    private var observers: [NSObjectProtocol] = []

    var isMuted = false
    /// Under tests nothing is heard: the simulator plays through the Mac's
    /// speakers. Unit tests run inside the app (XCTest's configuration is in
    /// the environment); the walk-throughs launch it with -silentAudio YES.
    static let silentForTests = ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
        || UserDefaults.standard.bool(forKey: "silentAudio")
    /// Keep playing with the app in the background (the soundtrack player).
    /// The app may run in the background for that, so every other sound
    /// stops when it leaves the screen, as before.
    var playsInBackground = false
    /// This game's volume (its own settings), 0...1.
    var volume: Float = 1 { didSet { sourceNode?.volume = volume } }

    /// Half a second of room; the frame loop keeps it filled to `targetSeconds`.
    static let capacitySeconds = 0.5

    init(sampleRate: Double = AudioOutput.defaultSampleRate) {
        self.sampleRate = sampleRate
        self.ring = SampleRing(capacityFrames: Int(sampleRate * Self.capacitySeconds))
    }

    /// How much sound to keep ready for the output: enough for two of its
    /// requests plus a margin, at least 60 ms (the built-in speaker).
    static func targetSeconds(ioBufferDuration: TimeInterval) -> Double {
        min(max(0.06, ioBufferDuration * 2 + 0.03), capacitySeconds * 0.6)
    }

    func start() {
        // Already set up (e.g. back from the background after the engine stopped):
        // just start it again. A second source would split the sound between them.
        if sourceNode != nil {
            try? AVAudioSession.sharedInstance().setActive(true)
            if !engine.isRunning { startEngine() }
            return
        }
        let session = AVAudioSession.sharedInstance()
        // Category and mixing follow Settings > Audio (default: play even on
        // silent, and pause music apps).
        AudioSettings.apply()
        preferSessionSettings()
        do {
            try session.setActive(true)
        } catch {
            print("[PocketPlay] setActive failed: \(error)")
        }

        guard let format = AVAudioFormat(commonFormat: .pcmFormatFloat32, sampleRate: sampleRate,
                                         channels: 2, interleaved: false) else { return }
        let ring = self.ring
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let muted = (self?.isMuted ?? true) || AudioOutput.silentForTests
            ring.read(into: left, right, frames: Int(frameCount), muted: muted)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        node.volume = volume
        sourceNode = node
        startEngine()

        let center = NotificationCenter.default
        // The engine stops itself when the output device changes; build it again for the new one.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                            queue: .main) { [weak self] _ in
            // A real device change stops the engine; a notice while it still runs needs nothing.
            guard let self, !self.engine.isRunning else { return }
            self.outputChanged()
        })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  [.newDeviceAvailable, .oldDeviceUnavailable, .override].contains(reason) else { return }
            self?.outputChanged()
        })
        observers.append(center.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil,
                                            queue: .main) { [weak self] _ in
            guard let self, !self.playsInBackground else { return }
            self.engine.pause()
        })
        observers.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            try? AVAudioSession.sharedInstance().setActive(true)
            self?.outputChanged()
        })
    }

    private func preferSessionSettings() {
        let session = AVAudioSession.sharedInstance()
        try? session.setPreferredSampleRate(sampleRate)
        try? session.setPreferredIOBufferDuration(0.01)
    }

    /// Starts the engine for the device as it is now. The mixer converts the
    /// game's 48 kHz sound to the device's rate when the engine starts.
    private func startEngine() {
        updateTarget()
        // While a device is coming or going the output can have no format yet; the next change starts it.
        let output = engine.outputNode.outputFormat(forBus: 0)
        guard output.sampleRate > 0, output.channelCount > 0 else { return }
        engine.prepare()
        do {
            try engine.start()
        } catch {
            print("[PocketPlay] engine.start failed: \(error)")
        }
    }

    private var rebuildPending = false

    /// A new output device. Several notices arrive for one change, so they're
    /// gathered into a single restart a moment later. The restart changes no
    /// session settings, so it can't set off another notice.
    private func outputChanged() {
        guard sourceNode != nil, !rebuildPending else { return }
        rebuildPending = true
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
            guard let self else { return }
            self.rebuildPending = false
            guard self.sourceNode != nil else { return }
            let session = AVAudioSession.sharedInstance()
            print(String(format: "[PocketPlay] audio output changed: %@, io %.0f ms",
                         session.currentRoute.outputs.first?.portType.rawValue ?? "none",
                         session.ioBufferDuration * 1000))
            self.engine.stop()
            self.engine.reset()
            self.startEngine()
            // Start the new device with its full cushion (a moment of silence) so it never runs dry.
            self.ring.reset(silenceSeconds: self.ring.targetSeconds, sampleRate: self.sampleRate)
        }
    }

    private func updateTarget() {
        ring.targetSeconds = Self.targetSeconds(ioBufferDuration: AVAudioSession.sharedInstance().ioBufferDuration)
    }

    func stop() {
        rebuildPending = false
        observers.forEach(NotificationCenter.default.removeObserver)
        observers = []
        engine.stop()
        if let node = sourceNode { engine.detach(node) }
        sourceNode = nil
        ring.clear()
    }

    /// Drops buffered audio, e.g. when the speed changes.
    func clearBuffer() { ring.clear() }

    /// Called from the emulation thread with interleaved stereo samples.
    func push(_ samples: UnsafePointer<Int16>, frames: Int) {
        ring.write(samples, frames: frames)
    }

    /// Lets the frame loop nudge its speed to keep the buffer from draining or overflowing.
    var bufferedFraction: Double { ring.fillFraction }

    /// How far the buffered sound is from where it should be, in seconds (negative: too little).
    var bufferError: Double { ring.bufferError(sampleRate: sampleRate) }

    var isEngineRunning: Bool { engine.isRunning }

    /// When sound first played (0 until it has).
    var firstSoundAt: CFTimeInterval { ring.firstSoundAt }

    /// Sound sources attached to the engine (for the tests: there should never be more than one).
    var sourceNodeCount: Int { engine.attachedNodes.filter { $0 is AVAudioSourceNode }.count }
}

/// Lock-protected ring buffer of interleaved stereo int16 samples.
final class SampleRing {
    private var storage: [Int16]
    private let capacity: Int  // in frames
    private var readIndex = 0
    private var count = 0      // frames buffered
    private var lock = os_unfair_lock()
    private var target = 0.06
    /// Plays only once a full cushion is buffered: at start, and again after running dry,
    /// so a slow first frame or a hiccup gives one clean pause instead of crackling.
    private var primed = false
    /// Frames of fade-in left after (re)priming, so sound never starts with a click.
    private var fadeIn = 0
    static let fadeFrames = 192   // 4 ms at 48 kHz
    /// When the first sound was played (for the launch timing log).
    private var firstSound: CFTimeInterval = 0
    var firstSoundAt: CFTimeInterval {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return firstSound
    }

    /// Seconds of sound the frame loop aims to keep buffered.
    var targetSeconds: Double {
        get { os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }; return target }
        set { os_unfair_lock_lock(&lock); target = newValue; os_unfair_lock_unlock(&lock) }
    }

    /// Empties the buffer, then queues silence so playback starts with a cushion.
    func reset(silenceSeconds: Double, sampleRate: Double) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        readIndex = 0
        count = min(Int(silenceSeconds * sampleRate), capacity)
        for i in 0..<(count * 2) { storage[i] = 0 }
        primed = true
        fadeIn = 0
    }

    func bufferError(sampleRate: Double) -> Double {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return Double(count) / sampleRate - target
    }

    /// Smoothing off plays samples exactly as written, as soon as there are any (tests).
    private let smooth: Bool

    init(capacityFrames: Int, smooth: Bool = true) {
        capacity = capacityFrames
        self.smooth = smooth
        storage = [Int16](repeating: 0, count: capacityFrames * 2)
    }

    var fillFraction: Double {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return Double(count) / Double(capacity)
    }

    func clear() {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        readIndex = 0
        count = 0
        primed = false
    }

    func write(_ samples: UnsafePointer<Int16>, frames: Int) {
        guard frames > 0 else { return }
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        // More than fits: only the newest `capacity` frames matter.
        let skip = max(frames - capacity, 0)
        let source = samples + skip * 2
        let incoming = frames - skip
        // Full: drop the oldest frames so latency stays bounded.
        let overflow = max(count + incoming - capacity, 0)
        readIndex = (readIndex + overflow) % capacity
        count -= overflow
        // Copy in at most two blocks: up to the end of the storage, then from its start.
        let writeIndex = (readIndex + count) % capacity
        let first = min(incoming, capacity - writeIndex)
        storage.withUnsafeMutableBufferPointer { buffer in
            let base = buffer.baseAddress!
            (base + writeIndex * 2).update(from: source, count: first * 2)
            if incoming > first {
                base.update(from: source + first * 2, count: (incoming - first) * 2)
            }
        }
        count += incoming
    }

    func read(into left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int, muted: Bool) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        let scale: Float = muted ? 0 : 1.0 / 32768.0
        // Not playing yet: wait for the cushion (target, at most what one request needs more).
        if smooth && !primed {
            let cushion = Int(target * 48_000)
            guard count >= max(cushion, frames) else {
                left.update(repeating: 0, count: frames)
                right.update(repeating: 0, count: frames)
                return
            }
            primed = true
            fadeIn = Self.fadeFrames
            if firstSound == 0 { firstSound = CACurrentMediaTime() }
        }
        let available = min(frames, count)
        storage.withUnsafeBufferPointer { buffer in
            let base = buffer.baseAddress!
            var done = 0
            // At most two blocks: up to the end of the storage, then from its start.
            while done < available {
                let run = min(available - done, capacity - readIndex)
                let source = base + readIndex * 2
                for i in 0..<run {
                    left[done + i] = Float(source[i * 2]) * scale
                    right[done + i] = Float(source[i * 2 + 1]) * scale
                }
                done += run
                readIndex = (readIndex + run) % capacity
            }
        }
        count -= available
        // Ease in after starting, so the first sample isn't a step.
        if fadeIn > 0 {
            let n = min(fadeIn, available)
            for i in 0..<n {
                let g = Float(Self.fadeFrames - fadeIn + i + 1) / Float(Self.fadeFrames)
                left[i] *= g; right[i] *= g
            }
            fadeIn -= n
        }
        if available < frames && smooth {
            // Ran dry: ease out what's left rather than cut off, and wait for a full cushion again.
            let n = min(available, Self.fadeFrames)
            for i in 0..<n {
                let g = Float(n - i) / Float(n)
                left[available - n + i] *= g; right[available - n + i] *= g
            }
            primed = false
        }
        if available < frames {
            (left + available).update(repeating: 0, count: frames - available)
            (right + available).update(repeating: 0, count: frames - available)
        }
    }
}
