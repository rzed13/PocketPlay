// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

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
}
