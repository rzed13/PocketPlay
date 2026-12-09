// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

final class AudioOutputTests: XCTestCase {
    /// Outputs that ask for sound in big chunks (AirPlay) get more kept ready.
    func testBufferTargetFollowsTheOutput() {
        XCTAssertEqual(AudioOutput.targetSeconds(ioBufferDuration: 0.005), 0.06, accuracy: 0.0001)
        XCTAssertEqual(AudioOutput.targetSeconds(ioBufferDuration: 0.1), 0.23, accuracy: 0.0001)
        XCTAssertEqual(AudioOutput.targetSeconds(ioBufferDuration: 1), AudioOutput.capacitySeconds * 0.6,
                       accuracy: 0.0001)
    }

    /// Starting again (back from the background, or resuming) reuses the one
    /// sound source; two would split the sound between them.
    func testStartingTwiceKeepsOneSource() {
        let audio = AudioOutput()
        audio.isMuted = true
        audio.start()
        audio.start()
        XCTAssertEqual(audio.sourceNodeCount, 1)
        audio.stop()
        XCTAssertEqual(audio.sourceNodeCount, 0)
        audio.start()
        XCTAssertEqual(audio.sourceNodeCount, 1)
        audio.stop()
    }

    /// Samples come out in order across the end of the storage, and an
    /// overfull buffer keeps the newest ones.
    func testRingWrapsAndDropsTheOldest() {
        let ring = SampleRing(capacityFrames: 8, smooth: false)
        func write(_ values: ClosedRange<Int>) {
            let samples = values.flatMap { [Int16($0), Int16(-$0)] }
            samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: values.count) }
        }
        func read(_ frames: Int) -> [Int] {
            var left = [Float](repeating: 9, count: frames), right = left
            ring.read(into: &left, &right, frames: frames, muted: false)
            for i in 0..<frames { XCTAssertEqual(left[i], -right[i]) }
            return left.map { Int(($0 * 32768).rounded()) }
        }
        write(1...6)
        XCTAssertEqual(read(4), [1, 2, 3, 4])
        write(7...12)                       // wraps round the end
        XCTAssertEqual(read(8), [5, 6, 7, 8, 9, 10, 11, 12])
        XCTAssertEqual(read(2), [0, 0], "empty: silence")
        write(1...5)
        write(6...11)                       // 11 into 8: the 3 oldest go
        XCTAssertEqual(read(10), [4, 5, 6, 7, 8, 9, 10, 11, 0, 0])
        write(1...20)                       // more than fits in one go
        XCTAssertEqual(read(8), Array(13...20))
    }

    /// A big request with enough buffered plays without gaps.
    func testRingServesBigRequestsWithoutGaps() {
        let ring = SampleRing(capacityFrames: 24_000)
        ring.targetSeconds = 0.1
        let samples = [Int16](repeating: 1000, count: 9600)   // 4800 frames = 100 ms at 48 kHz
        samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: 4800) }
        XCTAssertEqual(ring.bufferError(sampleRate: 48_000), 0, accuracy: 0.0001)
        var left = [Float](repeating: 0, count: 4096), right = left
        ring.read(into: &left, &right, frames: 4096, muted: false)
        XCTAssertTrue(left.allSatisfy { $0 > 0 } && right.allSatisfy { $0 > 0 })
        XCTAssertEqual(ring.bufferError(sampleRate: 48_000), (4800.0 - 4096) / 48_000 - 0.1, accuracy: 0.0001)

        // A new output starts at its target, in silence.
        ring.reset(silenceSeconds: 0.1, sampleRate: 48_000)
        XCTAssertEqual(ring.bufferError(sampleRate: 48_000), 0, accuracy: 0.0001)
        ring.read(into: &left, &right, frames: 4096, muted: false)
        XCTAssertTrue(left.allSatisfy { $0 == 0 })
    }

    /// At launch (and after running dry) nothing plays until a full cushion is buffered,
    /// then it eases in; running dry eases out instead of cutting off.
    func testSoundWaitsForACushionAndEasesInAndOut() {
        let ring = SampleRing(capacityFrames: 24_000)
        ring.targetSeconds = 0.06                               // 2880 frames
        func write(_ frames: Int) {
            let samples = [Int16](repeating: 16_384, count: frames * 2)
            samples.withUnsafeBufferPointer { ring.write($0.baseAddress!, frames: frames) }
        }
        var left = [Float](repeating: 9, count: 512), right = left
        write(1000)                                             // a slow first frame: not enough yet
        ring.read(into: &left, &right, frames: 512, muted: false)
        XCTAssertTrue(left.allSatisfy { $0 == 0 }, "silent until the cushion is there")
        XCTAssertEqual(ring.firstSoundAt, 0)
        write(2000)                                             // 3000 buffered: plays
        ring.read(into: &left, &right, frames: 512, muted: false)
        XCTAssertGreaterThan(ring.firstSoundAt, 0)
        XCTAssertLessThan(left[0], 0.05, "eases in")
        XCTAssertEqual(left[SampleRing.fadeFrames], 0.5, accuracy: 0.001, "then full level")
        XCTAssertTrue(zip(left, left.dropFirst()).prefix(SampleRing.fadeFrames).allSatisfy { $0.0 <= $0.1 })
        // Drain to a short read: the tail eases out to silence.
        for _ in 0..<4 { ring.read(into: &left, &right, frames: 512, muted: false) }   // 3000-512*5 = 440 left
        ring.read(into: &left, &right, frames: 512, muted: false)
        XCTAssertLessThan(left[439], 0.01, "eases out")
        XCTAssertTrue(left[440...].allSatisfy { $0 == 0 })
        write(1000)                                             // a little back: still waits for the cushion
        ring.read(into: &left, &right, frames: 512, muted: false)
        XCTAssertTrue(left.allSatisfy { $0 == 0 })
    }
}
