// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation

/// Applies ROM patches (IPS, BPS, UPS) to a game in memory. The game's own
/// file is never changed. BPS and UPS patches say which game they're for and
/// what the result should be: both are checked.
enum ROMPatcher {
    enum PatchError: LocalizedError, Equatable {
        case unknownFormat
        case damaged
        case wrongGame
        case badResult

        var errorDescription: String? {
            switch self {
            case .unknownFormat: return "This isn't an IPS, BPS or UPS patch."
            case .damaged: return "The patch file is damaged or incomplete."
            case .wrongGame: return "This patch is for a different version of the game."
            case .badResult: return "The patched game didn't come out as the patch expects."
            }
        }
    }

    /// The format a patch file is in, from its first bytes.
    static func format(of patch: Data) -> String? {
        if patch.starts(with: Array("PATCH".utf8)) { return "ips" }
        if patch.starts(with: Array("BPS1".utf8)) { return "bps" }
        if patch.starts(with: Array("UPS1".utf8)) { return "ups" }
        return nil
    }

    static func apply(_ patch: Data, to rom: Data) throws -> Data {
        let patch = [UInt8](patch), rom = [UInt8](rom)
        switch format(of: Data(patch)) {
        case "ips": return Data(try ips(patch, rom))
        case "bps": return Data(try bps(patch, rom))
        case "ups": return Data(try ups(patch, rom))
        default: throw PatchError.unknownFormat
        }
    }

    // MARK: IPS

    private static func ips(_ patch: [UInt8], _ rom: [UInt8]) throws -> [UInt8] {
        var out = rom
        var at = 5
        func byte() throws -> Int {
            guard at < patch.count else { throw PatchError.damaged }
            defer { at += 1 }
            return Int(patch[at])
        }
        while true {
            guard at + 3 <= patch.count else { throw PatchError.damaged }
            if patch[at] == 0x45, patch[at + 1] == 0x4F, patch[at + 2] == 0x46 {   // "EOF"
                at += 3
                // Some patches end with the size to cut the game to.
                if at + 3 <= patch.count {
                    let size = Int(patch[at]) << 16 | Int(patch[at + 1]) << 8 | Int(patch[at + 2])
                    if size < out.count { out.removeSubrange(size...) }
                }
                return out
            }
            let offset = try byte() << 16 | byte() << 8 | byte()
            var size = try byte() << 8 | byte()
            var run: UInt8?
            if size == 0 {
                size = try byte() << 8 | byte()
                run = UInt8(try byte())
            }
            if offset + size > out.count { out += [UInt8](repeating: 0, count: offset + size - out.count) }
            if let run {
                for i in 0..<size { out[offset + i] = run }
            } else {
                guard at + size <= patch.count else { throw PatchError.damaged }
                out.replaceSubrange(offset..<offset + size, with: patch[at..<at + size])
                at += size
            }
        }
    }

    // MARK: BPS and UPS

    /// The variable-length numbers BPS and UPS use.
    private static func number(_ patch: [UInt8], _ at: inout Int, end: Int) throws -> Int {
        var value = 0, shift = 1
        while true {
            guard at < end else { throw PatchError.damaged }
            let x = Int(patch[at])
            at += 1
            value += (x & 0x7F) * shift
            if x & 0x80 != 0 { return value }
            guard shift < 1 << 49 else { throw PatchError.damaged }
            shift <<= 7
            value += shift
        }
    }

    private static func footer(_ patch: [UInt8]) throws -> (source: UInt32, target: UInt32) {
        guard patch.count >= 16 else { throw PatchError.damaged }
        func word(_ at: Int) -> UInt32 {
            UInt32(patch[at]) | UInt32(patch[at + 1]) << 8 | UInt32(patch[at + 2]) << 16 | UInt32(patch[at + 3]) << 24
        }
        let n = patch.count
        guard CRC32.checksum(patch[0..<n - 4]) == word(n - 4) else { throw PatchError.damaged }
        return (word(n - 12), word(n - 8))
    }

    private static func bps(_ patch: [UInt8], _ rom: [UInt8]) throws -> [UInt8] {
        let crcs = try footer(patch)
        guard CRC32.checksum(rom[...]) == crcs.source else { throw PatchError.wrongGame }
        let end = patch.count - 12
        var at = 4
        let sourceSize = try number(patch, &at, end: end)
        let targetSize = try number(patch, &at, end: end)
        let metadata = try number(patch, &at, end: end)
        guard sourceSize == rom.count, targetSize < 1 << 30, at + metadata <= end else { throw PatchError.wrongGame }
        at += metadata
        var out = [UInt8](repeating: 0, count: targetSize)
        var written = 0, sourceFrom = 0, targetFrom = 0
        while at < end {
            let data = try number(patch, &at, end: end)
            let length = (data >> 2) + 1
            guard written + length <= targetSize else { throw PatchError.damaged }
            switch data & 3 {
            case 0:   // the game's own bytes, where they are
                guard written + length <= rom.count else { throw PatchError.damaged }
                out.replaceSubrange(written..<written + length, with: rom[written..<written + length])
            case 1:   // new bytes from the patch
                guard at + length <= end else { throw PatchError.damaged }
                out.replaceSubrange(written..<written + length, with: patch[at..<at + length])
                at += length
            case 2:   // the game's bytes from elsewhere
                let move = try number(patch, &at, end: end)
                sourceFrom += (move & 1 != 0 ? -1 : 1) * (move >> 1)
                guard sourceFrom >= 0, sourceFrom + length <= rom.count else { throw PatchError.damaged }
                out.replaceSubrange(written..<written + length, with: rom[sourceFrom..<sourceFrom + length])
                sourceFrom += length
            default:  // bytes already written (may overlap, one at a time)
                let move = try number(patch, &at, end: end)
                targetFrom += (move & 1 != 0 ? -1 : 1) * (move >> 1)
                guard targetFrom >= 0, targetFrom < written else { throw PatchError.damaged }
                for i in 0..<length { out[written + i] = out[targetFrom + i] }
                targetFrom += length
            }
            written += length
        }
        guard CRC32.checksum(out[...]) == crcs.target else { throw PatchError.badResult }
        return out
    }

    private static func ups(_ patch: [UInt8], _ rom: [UInt8]) throws -> [UInt8] {
        let crcs = try footer(patch)
        guard CRC32.checksum(rom[...]) == crcs.source else { throw PatchError.wrongGame }
        let end = patch.count - 12
        var at = 4
        let sourceSize = try number(patch, &at, end: end)
        let targetSize = try number(patch, &at, end: end)
        guard sourceSize == rom.count, targetSize < 1 << 30 else { throw PatchError.wrongGame }
        var out = [UInt8](repeating: 0, count: targetSize)
        out.replaceSubrange(0..<min(rom.count, targetSize), with: rom[0..<min(rom.count, targetSize)])
        var offset = 0
        while at < end {
            offset += try number(patch, &at, end: end)
            while true {
                guard at < end else { throw PatchError.damaged }
                let x = patch[at]
                at += 1
                if offset < targetSize { out[offset] = (offset < rom.count ? rom[offset] : 0) ^ x }
                offset += 1
                if x == 0 { break }
            }
        }
        guard CRC32.checksum(out[...]) == crcs.target else { throw PatchError.badResult }
        return out
    }
}
