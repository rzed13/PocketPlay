// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Compression
import EmuCore
import Foundation

/// What an import did, for the summary shown after it.
struct ImportSummary: Equatable {
    var imported: [String] = []
    /// Already in the library (the same game file, by SHA-1).
    var duplicates: [String] = []
    /// Not a game PocketPlay plays, with why.
    var skipped: [String] = []
    /// Titles of games that got a save from the import.
    var savesAdded: [String] = []
    /// Games whose save states (and resume point) were set aside, with how many, so they start from the imported save.
    var statesCleared: [String] = []
    /// Titles of games that already had this very save.
    var savesUnchanged: [String] = []
    /// Titles of games that already had a different save: the player chooses which to keep.
    var savesToChoose: [String] = []
    /// Saves that match no game yet: the library asks which game each is for.
    var savesUnmatched: [String] = []

    var hasSaves: Bool { !(savesAdded.isEmpty && savesUnchanged.isEmpty && savesToChoose.isEmpty && savesUnmatched.isEmpty) }
    var isEmpty: Bool { imported.isEmpty && duplicates.isEmpty && skipped.isEmpty && !hasSaves }

    mutating func add(_ other: ImportSummary) {
        imported += other.imported
        duplicates += other.duplicates
        skipped += other.skipped
        savesAdded += other.savesAdded
        statesCleared += other.statesCleared
        savesUnchanged += other.savesUnchanged
        savesToChoose += other.savesToChoose
        savesUnmatched += other.savesUnmatched
    }

    /// Saves that wait on the player (a choice, or which game they're for).
    var needsAnswer: Bool { !savesToChoose.isEmpty || !savesUnmatched.isEmpty }

    var title: String {
        if !imported.isEmpty { return imported.count == 1 ? "1 Game Imported" : "\(imported.count) Games Imported" }
        if !savesAdded.isEmpty { return savesAdded.count == 1 ? "1 Save Imported" : "\(savesAdded.count) Saves Imported" }
        if needsAnswer { return "Saves Need Your Choice" }
        if !savesUnchanged.isEmpty { return "Saves Already Up to Date" }
        return "No New Games"
    }

    var message: String {
        var lines: [String] = []
        if !imported.isEmpty { lines.append("Added: " + Self.list(imported)) }
        if !duplicates.isEmpty { lines.append("Already in your library: " + Self.list(duplicates)) }
        if !savesAdded.isEmpty { lines.append("Saves added for: " + Self.list(savesAdded)) }
        if !statesCleared.isEmpty {
            lines.append("Save states and resume point cleared for: " + Self.list(statesCleared)
                         + ".\nThese games start from the imported save. Their old states were copied to Sync Backups, not erased; ask if you'd like them gone for good.")
        }
        if !savesUnchanged.isEmpty { lines.append("Already had this save: " + Self.list(savesUnchanged)) }
        if !savesToChoose.isEmpty {
            lines.append("These games already have a different save: " + Self.list(savesToChoose)
                         + ".\nYou choose which to keep. The one you don't use is copied to Sync Backups.")
        }
        if !savesUnmatched.isEmpty {
            lines.append("No game in your library matches: " + Self.list(savesUnmatched)
                         + ".\nBack in the library you're asked which game each is for. Add the game first if it isn't there.")
        }
        if !skipped.isEmpty { lines.append("Skipped:\n" + skipped.prefix(8).joined(separator: "\n")
                                           + (skipped.count > 8 ? "\n…and \(skipped.count - 8) more" : "")) }
        return lines.joined(separator: "\n\n")
    }

    private static func list(_ names: [String]) -> String {
        names.count <= 6 ? names.joined(separator: ", ") : names.prefix(6).joined(separator: ", ") + " and \(names.count - 6) more"
    }
}

/// Finds the games in what the player picked: files, folders (and the folders
/// in them) and .zip and .7z archives. Each game is handed to `add`.
enum GameFileFinder {
    static let archiveExtensions: Set<String> = ["zip", "7z"]

    /// Calls `add` with each game (or save) file found, extracted to a temporary
    /// file when it was in an archive, and `skip` with each thing that isn't one.
    static func walk(_ url: URL, scratch: URL, skip: (String) -> Void, add: (URL, String) -> Void) {
        let fm = FileManager.default
        var isDirectory: ObjCBool = false
        guard fm.fileExists(atPath: url.path, isDirectory: &isDirectory) else { return }
        if isDirectory.boolValue {
            let items = (try? fm.contentsOfDirectory(at: url, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
            for item in items.sorted(by: { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }) {
                walk(item, scratch: scratch, skip: skip, add: add)
            }
            return
        }
        let ext = url.pathExtension.lowercased()
        if ext == "zip" {
            extractZip(url, scratch: scratch, skip: skip, add: add)
        } else if ext == "7z" {
            extract7z(url, scratch: scratch, skip: skip, add: add)
        } else if GamePlatform(fileExtension: ext) != nil || DeltaSave.isSaveFile(url.lastPathComponent) {
            add(url, url.lastPathComponent)
        } else if ext == "svs" {
            skip("\(url.lastPathComponent): a Delta save state, which only works in Delta. Export the game's own save instead")
        } else if ext == "icloud" {
            skip("\(url.lastPathComponent): not downloaded from iCloud yet. Open it in Files to download it, then try again")
        } else {
            skip("\(url.lastPathComponent): not a game file")
        }
    }

    private static func playable(_ name: String) -> Bool {
        GamePlatform(fileExtension: (name as NSString).pathExtension) != nil || DeltaSave.isSaveFile(name)
    }

    private static func extractZip(_ url: URL, scratch: URL, skip: (String) -> Void, add: (URL, String) -> Void) {
        guard let zip = try? ZipArchive(url: url) else {
            return skip("\(url.lastPathComponent): couldn't be opened as a zip")
        }
        var found = false
        for entry in zip.entries where !entry.isDirectory {
            let name = (entry.name as NSString).lastPathComponent
            guard playable(name) else { continue }
            found = true
            let out = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(name)
            do {
                try FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
                try zip.extract(entry, to: out)
                add(out, name)
            } catch {
                skip("\(name) in \(url.lastPathComponent): \(error.localizedDescription)")
            }
        }
        if !found { skip("\(url.lastPathComponent): no games inside") }
    }

    private static func extract7z(_ url: URL, scratch: URL, skip: (String) -> Void, add: (URL, String) -> Void) {
        guard let archive = ar7z_open(url.path) else {
            return skip("\(url.lastPathComponent): couldn't be opened as a 7z archive")
        }
        defer { ar7z_close(archive) }
        var found = false
        var buffer = [CChar](repeating: 0, count: 1024)
        for index in 0..<ar7z_count(archive) where !ar7z_is_directory(archive, index) {
            guard ar7z_name(archive, index, &buffer, buffer.count) else { continue }
            let name = (String(cString: buffer) as NSString).lastPathComponent
            guard playable(name) else { continue }
            found = true
            let out = scratch.appendingPathComponent(UUID().uuidString, isDirectory: true).appendingPathComponent(name)
            try? FileManager.default.createDirectory(at: out.deletingLastPathComponent(), withIntermediateDirectories: true)
            if ar7z_extract(archive, index, out.path) {
                add(out, name)
            } else {
                skip("\(name) in \(url.lastPathComponent): couldn't be extracted")
            }
        }
        if !found { skip("\(url.lastPathComponent): no games inside") }
    }
}

/// Reads .zip files: stored and deflated entries, zip64 included. Entries are
/// written out a piece at a time, so a large game never sits whole in memory.
struct ZipArchive {
    struct Entry {
        let name: String
        let method: UInt16
        let flags: UInt16
        let crc: UInt32
        let compressedSize: UInt64
        let size: UInt64
        let localOffset: UInt64
        var isDirectory: Bool { name.hasSuffix("/") }
    }

    enum ZipError: LocalizedError {
        case notAZip, unsupported, damaged
        var errorDescription: String? {
            switch self {
            case .notAZip: return "not a zip file"
            case .unsupported: return "compressed in a way PocketPlay can't read, or password-protected"
            case .damaged: return "the zip file is damaged"
            }
        }
    }

    let url: URL
    private(set) var entries: [Entry] = []

    init(url: URL) throws {
        self.url = url
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        let fileSize = try handle.seekToEnd()
        let tailLength = min(fileSize, 65_557)
        try handle.seek(toOffset: fileSize - tailLength)
        let tail = [UInt8](try handle.read(upToCount: Int(tailLength)) ?? Data())
        guard tail.count >= 22,
              let end = stride(from: tail.count - 22, through: 0, by: -1).first(where: { Self.u32(tail, $0) == 0x0605_4B50 })
        else { throw ZipError.notAZip }
        var count = UInt64(Self.u16(tail, end + 10))
        var directorySize = UInt64(Self.u32(tail, end + 12))
        var directoryOffset = UInt64(Self.u32(tail, end + 16))
        // Zip64: the real numbers are in another record, found through a locator just before.
        if directoryOffset == 0xFFFF_FFFF || count == 0xFFFF, end >= 20, Self.u32(tail, end - 20) == 0x0706_4B50 {
            let recordOffset = Self.u64(tail, end - 20 + 8)
            try handle.seek(toOffset: recordOffset)
            let record = [UInt8](try handle.read(upToCount: 56) ?? Data())
            guard record.count == 56, Self.u32(record, 0) == 0x0606_4B50 else { throw ZipError.damaged }
            count = Self.u64(record, 32)
            directorySize = Self.u64(record, 40)
            directoryOffset = Self.u64(record, 48)
        }
        guard directoryOffset + directorySize <= fileSize, directorySize < 64 << 20 else { throw ZipError.damaged }
        try handle.seek(toOffset: directoryOffset)
        let directory = [UInt8](try handle.read(upToCount: Int(directorySize)) ?? Data())
        var at = 0
        for _ in 0..<count {
            guard at + 46 <= directory.count, Self.u32(directory, at) == 0x0201_4B50 else { throw ZipError.damaged }
            let nameLength = Int(Self.u16(directory, at + 28)), extraLength = Int(Self.u16(directory, at + 30))
            let commentLength = Int(Self.u16(directory, at + 32))
            guard at + 46 + nameLength + extraLength <= directory.count else { throw ZipError.damaged }
            let nameBytes = directory[at + 46..<at + 46 + nameLength]
            let name = String(decoding: nameBytes, as: UTF8.self)
            var compressed = UInt64(Self.u32(directory, at + 20)), size = UInt64(Self.u32(directory, at + 24))
            var offset = UInt64(Self.u32(directory, at + 42))
            // Zip64 sizes and offset, in the extra field, for the ones that didn't fit.
            var extra = at + 46 + nameLength
            let extraEnd = extra + extraLength
            while extra + 4 <= extraEnd {
                let id = Self.u16(directory, extra), length = Int(Self.u16(directory, extra + 2))
                if id == 0x0001 {
                    var field = extra + 4
                    if size == 0xFFFF_FFFF, field + 8 <= extraEnd { size = Self.u64(directory, field); field += 8 }
                    if compressed == 0xFFFF_FFFF, field + 8 <= extraEnd { compressed = Self.u64(directory, field); field += 8 }
                    if offset == 0xFFFF_FFFF, field + 8 <= extraEnd { offset = Self.u64(directory, field) }
                }
                extra += 4 + length
            }
            entries.append(Entry(name: name, method: Self.u16(directory, at + 10), flags: Self.u16(directory, at + 8),
                                 crc: Self.u32(directory, at + 16), compressedSize: compressed, size: size,
                                 localOffset: offset))
            at += 46 + nameLength + extraLength + commentLength
        }
    }

    func extract(_ entry: Entry, to destination: URL) throws {
        guard entry.flags & 1 == 0, entry.method == 0 || entry.method == 8 else { throw ZipError.unsupported }
        let input = try FileHandle(forReadingFrom: url)
        defer { try? input.close() }
        try input.seek(toOffset: entry.localOffset)
        let header = [UInt8](try input.read(upToCount: 30) ?? Data())
        guard header.count == 30, Self.u32(header, 0) == 0x0403_4B50 else { throw ZipError.damaged }
        try input.seek(toOffset: entry.localOffset + 30 + UInt64(Self.u16(header, 26)) + UInt64(Self.u16(header, 28)))
        FileManager.default.createFile(atPath: destination.path, contents: nil)
        let output = try FileHandle(forWritingTo: destination)
        defer { try? output.close() }
        var crc: UInt32 = 0
        var written: UInt64 = 0
        func write(_ bytes: [UInt8]) {
            guard !bytes.isEmpty else { return }
            crc = CRC32.checksum(bytes[...], start: crc)
            written += UInt64(bytes.count)
            output.write(Data(bytes))
        }
        var remaining = entry.compressedSize
        let chunk = 1 << 20
        if entry.method == 0 {
            while remaining > 0 {
                guard let data = try input.read(upToCount: Int(min(UInt64(chunk), remaining))), !data.isEmpty else { throw ZipError.damaged }
                remaining -= UInt64(data.count)
                write([UInt8](data))
            }
        } else {
            try inflate(input: input, compressed: entry.compressedSize, chunk: chunk, write: write)
        }
        guard written == entry.size, crc == entry.crc else { throw ZipError.damaged }
    }

    /// Raw deflate, which is what Apple's zlib decoder reads.
    private func inflate(input: FileHandle, compressed: UInt64, chunk: Int, write: ([UInt8]) -> Void) throws {
        let placeholder = UnsafeMutablePointer<UInt8>.allocate(capacity: 1)
        defer { placeholder.deallocate() }
        var stream = compression_stream(dst_ptr: placeholder, dst_size: 0, src_ptr: placeholder, src_size: 0, state: nil)
        guard compression_stream_init(&stream, COMPRESSION_STREAM_DECODE, COMPRESSION_ZLIB) == COMPRESSION_STATUS_OK else {
            throw ZipError.unsupported
        }
        defer { compression_stream_destroy(&stream) }
        let outBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        let inBuffer = UnsafeMutablePointer<UInt8>.allocate(capacity: chunk)
        defer { outBuffer.deallocate(); inBuffer.deallocate() }
        var remaining = compressed
        while true {
            if stream.src_size == 0 && remaining > 0 {
                let data = try input.read(upToCount: Int(min(UInt64(chunk), remaining))) ?? Data()
                guard !data.isEmpty else { throw ZipError.damaged }
                remaining -= UInt64(data.count)
                data.copyBytes(to: inBuffer, count: data.count)
                stream.src_ptr = UnsafePointer(inBuffer)
                stream.src_size = data.count
            }
            stream.dst_ptr = outBuffer
            stream.dst_size = chunk
            let status = compression_stream_process(&stream, remaining == 0 ? Int32(COMPRESSION_STREAM_FINALIZE.rawValue) : 0)
            let produced = chunk - stream.dst_size
            write(Array(UnsafeBufferPointer(start: outBuffer, count: produced)))
            switch status {
            case COMPRESSION_STATUS_END: return
            case COMPRESSION_STATUS_OK:
                // All input read and nothing more coming out: the data ended early.
                if remaining == 0 && stream.src_size == 0 && produced == 0 { throw ZipError.damaged }
            default: throw ZipError.damaged
            }
        }
    }

    private static func u16(_ b: [UInt8], _ at: Int) -> UInt16 { UInt16(b[at]) | UInt16(b[at + 1]) << 8 }
    private static func u32(_ b: [UInt8], _ at: Int) -> UInt32 { UInt32(u16(b, at)) | UInt32(u16(b, at + 2)) << 16 }
    private static func u64(_ b: [UInt8], _ at: Int) -> UInt64 { UInt64(u32(b, at)) | UInt64(u32(b, at + 4)) << 32 }
}
