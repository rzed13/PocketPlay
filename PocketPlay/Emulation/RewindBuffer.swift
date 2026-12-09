// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// The game's recent past for rewind: snapshots of the console's state,
/// compressed in memory, oldest dropped first once there are `capacity` of
/// them or they'd take more than `memoryLimit` bytes.
final class RewindBuffer {
    let capacity: Int
    let memoryLimit: Int
    private var snapshots: [Data] = []
    private var bytes = 0
    private let lock = NSLock()

    init(capacity: Int, memoryLimit: Int) {
        self.capacity = capacity
        self.memoryLimit = memoryLimit
    }

    /// How often a snapshot is kept (in frames), how many, and the memory they
    /// may take, by console: about 30 seconds back. DS states are large, so
    /// fewer and further apart. 3DS: none (nil).
    static func plan(for platform: GamePlatform) -> (interval: Int, capacity: Int, memory: Int)? {
        switch platform {
        case .gb, .gbc: return (30, 60, 16 << 20)
        case .gba, .snes: return (30, 60, 48 << 20)
        case .nds: return (60, 30, 96 << 20)
        case .n3ds: return nil
        }
    }

    var count: Int { lock.withLock { snapshots.count } }
    var byteCount: Int { lock.withLock { bytes } }

    /// Adds a state (uncompressed), compressing it first.
    func push(_ state: Data) {
        guard let packed = try? (state as NSData).compressed(using: .lz4) as Data else { return }
        lock.withLock {
            snapshots.append(packed)
            bytes += packed.count
            while snapshots.count > capacity || (bytes > memoryLimit && snapshots.count > 1) {
                bytes -= snapshots.removeFirst().count
            }
        }
    }

    /// Takes the newest snapshot off, uncompressed.
    func pop() -> Data? {
        let packed: Data? = lock.withLock {
            guard let last = snapshots.popLast() else { return nil }
            bytes -= last.count
            return last
        }
        return packed.flatMap { try? ($0 as NSData).decompressed(using: .lz4) as Data }
    }

    func clear() {
        lock.withLock {
            snapshots.removeAll()
            bytes = 0
        }
    }
}
