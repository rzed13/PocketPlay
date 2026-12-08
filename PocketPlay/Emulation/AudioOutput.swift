// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import AVFoundation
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
    private var format: AVAudioFormat?
    private var observers: [NSObjectProtocol] = []

    var isMuted = false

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
        self.format = format
        let ring = self.ring
        let node = AVAudioSourceNode(format: format) { [weak self] _, _, frameCount, audioBufferList -> OSStatus in
            let buffers = UnsafeMutableAudioBufferListPointer(audioBufferList)
            guard buffers.count >= 2,
                  let left = buffers[0].mData?.assumingMemoryBound(to: Float.self),
                  let right = buffers[1].mData?.assumingMemoryBound(to: Float.self) else { return noErr }
            let muted = self?.isMuted ?? true
            ring.read(into: left, right, frames: Int(frameCount), muted: muted)
            return noErr
        }
        engine.attach(node)
        sourceNode = node
        connectAndStart()

        let center = NotificationCenter.default
        // The engine stops itself when the output device changes; build it again for the new one.
        observers.append(center.addObserver(forName: .AVAudioEngineConfigurationChange, object: engine,
                                            queue: .main) { [weak self] _ in self?.outputChanged() })
        observers.append(center.addObserver(forName: AVAudioSession.routeChangeNotification, object: nil,
                                            queue: .main) { [weak self] note in
            guard let raw = note.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                  let reason = AVAudioSession.RouteChangeReason(rawValue: raw),
                  [.newDeviceAvailable, .oldDeviceUnavailable, .override, .routeConfigurationChange]
                    .contains(reason) else { return }
            self?.outputChanged()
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

    /// Connects the game's sound to the mixer and the mixer to the device as it is now, then starts.
    private func connectAndStart() {
        guard let node = sourceNode, let format else { return }
        engine.disconnectNodeOutput(node)
        engine.disconnectNodeOutput(engine.mainMixerNode)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        // nil: the mixer converts to whatever rate and layout the device uses now.
        engine.connect(engine.mainMixerNode, to: engine.outputNode, format: nil)
        updateTarget()
        engine.prepare()
        do {
            try engine.start()
        } catch {
            print("[PocketPlay] engine.start failed: \(error)")
        }
    }

    /// A new output device: rebuild the engine for it and start fresh, so
    /// nothing queued at the old device's pace plays on the new one.
    private func outputChanged() {
        guard sourceNode != nil else { return }
        let session = AVAudioSession.sharedInstance()
        let output = engine.outputNode.outputFormat(forBus: 0)
        print(String(format: "[PocketPlay] audio output changed: %@ %.0f Hz, io %.0f ms, latency %.0f ms",
                     session.currentRoute.outputs.first?.portType.rawValue ?? "none", output.sampleRate,
                     session.ioBufferDuration * 1000, session.outputLatency * 1000))
        engine.stop()
        preferSessionSettings()
        connectAndStart()
        // Start the new device with its full cushion (a moment of silence) so it never runs dry.
        ring.reset(silenceSeconds: ring.targetSeconds, sampleRate: sampleRate)
    }

    private func updateTarget() {
        ring.targetSeconds = Self.targetSeconds(ioBufferDuration: AVAudioSession.sharedInstance().ioBufferDuration)
    }

    func stop() {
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
}

/// Lock-protected ring buffer of interleaved stereo int16 samples.
final class SampleRing {
    private var storage: [Int16]
    private let capacity: Int  // in frames
    private var readIndex = 0
    private var count = 0      // frames buffered
    private var lock = os_unfair_lock()
    private var target = 0.06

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
    }

    func bufferError(sampleRate: Double) -> Double {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        return Double(count) / sampleRate - target
    }

    init(capacityFrames: Int) {
        capacity = capacityFrames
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
    }

    func write(_ samples: UnsafePointer<Int16>, frames: Int) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        for i in 0..<frames {
            if count == capacity {
                // Full: drop the oldest frame so latency stays bounded.
                readIndex = (readIndex + 1) % capacity
                count -= 1
            }
            let writeIndex = (readIndex + count) % capacity
            storage[writeIndex * 2] = samples[i * 2]
            storage[writeIndex * 2 + 1] = samples[i * 2 + 1]
            count += 1
        }
    }

    func read(into left: UnsafeMutablePointer<Float>, _ right: UnsafeMutablePointer<Float>, frames: Int, muted: Bool) {
        os_unfair_lock_lock(&lock); defer { os_unfair_lock_unlock(&lock) }
        let scale: Float = muted ? 0 : 1.0 / 32768.0
        for i in 0..<frames {
            if count > 0 {
                left[i] = Float(storage[readIndex * 2]) * scale
                right[i] = Float(storage[readIndex * 2 + 1]) * scale
                readIndex = (readIndex + 1) % capacity
                count -= 1
            } else {
                left[i] = 0
                right[i] = 0
            }
        }
    }
}
