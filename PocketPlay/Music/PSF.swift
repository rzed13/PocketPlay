// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Compression
import Foundation

/// A PSF-family file (here, GSF: Game Boy Advance sound). A compressed
/// program, tags ("title", "length", "_lib"…) and, for a .minigsf, the
/// library file its program lays over.
struct PSFFile {
    enum PSFError: LocalizedError {
        case notPSF, damaged, missingLibrary(String), notROM
        var errorDescription: String? {
            switch self {
            case .notPSF: return "This isn't a GSF sound file."
            case .damaged: return "This sound file is damaged."
            case .missingLibrary(let name): return "\(name) is missing. Keep it in the same folder as the tracks."
            case .notROM: return "This GSF runs from RAM (multiboot), which isn't supported yet."
            }
        }
    }

    let version: UInt8
    let program: Data
    let tags: [String: String]

    init(url: URL) throws { try self.init(data: Data(contentsOf: url)) }

    init(data: Data) throws {
        let bytes = [UInt8](data)
        guard bytes.count >= 16, bytes[0] == 0x50, bytes[1] == 0x53, bytes[2] == 0x46 else { throw PSFError.notPSF }
        version = bytes[3]
        func u32(_ at: Int) -> Int { Int(bytes[at]) | Int(bytes[at + 1]) << 8 | Int(bytes[at + 2]) << 16 | Int(bytes[at + 3]) << 24 }
        let reserved = u32(4), packed = u32(8)
        let start = 16 + reserved
        guard start + packed <= bytes.count else { throw PSFError.damaged }
        program = packed > 0 ? try Self.inflate(Data(bytes[start..<(start + packed)])) : Data()
        var tags: [String: String] = [:]
        let tagStart = start + packed
        if bytes.count >= tagStart + 5, String(decoding: bytes[tagStart..<(tagStart + 5)], as: UTF8.self) == "[TAG]" {
            let text = String(decoding: bytes[(tagStart + 5)...], as: UTF8.self)
            for line in text.split(whereSeparator: \.isNewline) {
                guard let eq = line.firstIndex(of: "=") else { continue }
                let key = line[..<eq].trimmingCharacters(in: .whitespaces).lowercased()
                let value = line[line.index(after: eq)...].trimmingCharacters(in: .whitespaces)
                // A repeated key continues the value on a new line.
                tags[key] = tags[key].map { $0 + "\n" + value } ?? value
            }
        }
        self.tags = tags
    }

    /// zlib data (2-byte header, raw deflate, checksum) inflated.
    static func inflate(_ data: Data) throws -> Data {
        guard data.count > 2 else { throw PSFError.damaged }
        let raw = data.dropFirst(2)
        var output = Data()
        let bufferSize = 64 * 1024
        let stream = UnsafeMutablePointer<compression_stream>.allocate(capacity: 1)
        defer { stream.deallocate() }
        guard compression_stream_init(stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK
        else { throw PSFError.damaged }
        defer { compression_stream_destroy(stream) }
        let buffer = UnsafeMutablePointer<UInt8>.allocate(capacity: bufferSize)
        defer { buffer.deallocate() }
        try raw.withUnsafeBytes { (input: UnsafeRawBufferPointer) in
            stream.pointee.src_ptr = input.bindMemory(to: UInt8.self).baseAddress!
            stream.pointee.src_size = input.count
            while true {
                stream.pointee.dst_ptr = buffer
                stream.pointee.dst_size = bufferSize
                let status = compression_stream_process(stream, Int32(COMPRESSION_STREAM_FINALIZE.rawValue))
                output.append(buffer, count: bufferSize - stream.pointee.dst_size)
                if status == COMPRESSION_STATUS_END { break }
                guard status == COMPRESSION_STATUS_OK else { throw PSFError.damaged }
                if output.count > 64 << 20 { throw PSFError.damaged }
            }
        }
        return output
    }

    /// "m:ss.fff", "ss", "h:mm:ss" → seconds.
    static func seconds(_ text: String?) -> Double? {
        guard let text = text?.trimmingCharacters(in: .whitespaces), !text.isEmpty else { return nil }
        var total = 0.0
        for part in text.replacingOccurrences(of: ",", with: ".").split(separator: ":") {
            guard let value = Double(part) else { return nil }
            total = total * 60 + value
        }
        return total
    }

    var title: String? { tags["title"] }
    var length: Double? { Self.seconds(tags["length"]) }
    var fade: Double? { Self.seconds(tags["fade"]) }

    /// The GBA program image a .gsf/.minigsf plays: its libraries (`_lib`
    /// first, then the file itself, then `_lib2`, `_lib3`…) laid over each
    /// other, as a cartridge mGBA can run.
    static func gbaROM(for url: URL) throws -> Data {
        var rom = [UInt8]()
        var entry: UInt32?
        func lay(_ url: URL, depth: Int) throws {
            guard depth < 10 else { throw PSFError.damaged }
            let file = try PSFFile(url: url)
            guard file.version == 0x22 else { throw PSFError.notPSF }
            func library(_ key: String) throws {
                guard let name = file.tags[key] else { return }
                let lib = url.deletingLastPathComponent().appendingPathComponent(name)
                guard FileManager.default.fileExists(atPath: lib.path) else { throw PSFError.missingLibrary(name) }
                try lay(lib, depth: depth + 1)
            }
            try library("_lib")
            let p = [UInt8](file.program)
            if p.count >= 12 {
                func u32(_ at: Int) -> UInt32 { UInt32(p[at]) | UInt32(p[at + 1]) << 8 | UInt32(p[at + 2]) << 16 | UInt32(p[at + 3]) << 24 }
                if entry == nil { entry = u32(0) }
                let offset = Int(u32(4) & 0x01FF_FFFF), size = min(Int(u32(8)), p.count - 12)
                if rom.count < offset + size { rom += [UInt8](repeating: 0, count: offset + size - rom.count) }
                rom.replaceSubrange(offset..<(offset + size), with: p[12..<(12 + size)])
            }
            var n = 2
            while file.tags["_lib\(n)"] != nil { try library("_lib\(n)"); n += 1 }
        }
        try lay(url, depth: 0)
        guard entry.map({ $0 >> 24 == 0x08 }) ?? false, rom.count > 0xB2 else { throw PSFError.notROM }
        // mGBA knows a cartridge by these two bytes; rips sometimes clear the second.
        guard rom[3] == 0xEA else { throw PSFError.notROM }
        rom[0xB2] = 0x96
        return Data(rom)
    }
}
