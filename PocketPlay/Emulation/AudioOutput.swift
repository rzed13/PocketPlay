// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import AVFoundation
import os

/// Plays the core's stereo int16 samples through AVAudioEngine.
/// The emulation thread pushes samples; the audio thread pulls them.
final class AudioOutput {
    static let defaultSampleRate: Double = 48_000
    let sampleRate: Double

    private let engine = AVAudioEngine()
    private var sourceNode: AVAudioSourceNode?
    private let ring: SampleRing

    var isMuted = false

    init(sampleRate: Double = AudioOutput.defaultSampleRate) {
        self.sampleRate = sampleRate
        // About a quarter second of stereo audio.
        self.ring = SampleRing(capacityFrames: Int(sampleRate / 4))
    }

    func start() {
        let session = AVAudioSession.sharedInstance()
        // Category and mixing follow Settings > Audio (default: play even on
        // silent, and pause music apps).
        AudioSettings.apply()
        try? session.setPreferredSampleRate(sampleRate)
        try? session.setPreferredIOBufferDuration(0.01)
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
            let muted = self?.isMuted ?? true
            ring.read(into: left, right, frames: Int(frameCount), muted: muted)
            return noErr
        }
        engine.attach(node)
        engine.connect(node, to: engine.mainMixerNode, format: format)
        sourceNode = node
        do {
            try engine.start()
        } catch {
            print("[PocketPlay] engine.start failed: \(error)")
        }
    }

    func stop() {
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

    var isEngineRunning: Bool { engine.isRunning }
}

/// Lock-protected ring buffer of interleaved stereo int16 samples.
final class SampleRing {
    private var storage: [Int16]
    private let capacity: Int  // in frames
    private var readIndex = 0
    private var count = 0      // frames buffered
    private var lock = os_unfair_lock()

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
