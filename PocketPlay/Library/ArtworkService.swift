// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Foundation
import UIKit

/// Finds box art for games at runtime. Nothing is bundled with the app.
///
/// 1. Work out which No-Intro entry the game is, using the No-Intro lists
///    published by the libretro-database project (downloaded once per
///    console and cached). Tried in order:
///      a. CRC32 of the file
///      b. the cartridge serial in the game's header (preferring its region)
///      c. the cleaned-up title (file name and header title)
///      d. a fuzzy word match on the title
/// 2. Download "<name>.png" from the libretro-thumbnails Named_Boxarts set,
///    trying the other candidates for the same game if one image is missing.
/// 3. Cache it as Application Support/Library/Artwork/<game id>.png.
actor ArtworkService {
    static let shared = ArtworkService()

    /// No-Intro system names, which are also the thumbnail folder names.
    private static let systems = ["Nintendo - Game Boy", "Nintendo - Game Boy Color", "Nintendo - Game Boy Advance",
                                          "Nintendo - Super Nintendo Entertainment System"]

    private struct Entry {
        let name: String
        let system: String
        let serial: String?
        let key: String           // cleaned title
        let tokens: Set<String>   // cleaned title words
    }

    private let session: URLSession
    private let cacheFolder: URL
    private var entries: [Entry] = []
    private var byCRC: [UInt32: Entry]?
    private var bySerial: [String: [Entry]] = [:]
    private var byKey: [String: [Entry]] = [:]

    init() {
        let config = URLSessionConfiguration.default
        config.timeoutIntervalForRequest = 20
        config.httpAdditionalHeaders = ["User-Agent": "PocketPlay"]
        session = URLSession(configuration: config)
        cacheFolder = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("ArtworkIndex", isDirectory: true)
        try? FileManager.default.createDirectory(at: cacheFolder, withIntermediateDirectories: true)
    }

    /// Downloads art for one game into `destination`. Returns true on success.
    func fetchArtwork(romURL: URL, title: String, destination: URL) async -> Bool {
        await loadIndexIfNeeded()
        guard byCRC != nil else {
            log("artwork: couldn't download the No-Intro lists")
            return false
        }
        let data = (try? Data(contentsOf: romURL, options: .mappedIfSafe)) ?? Data()
        let header = Header(data)
        let crc = CRC32.checksum(data)
        log(String(format: "artwork: %@ size=%d crc=%08X header=\"%@\" serial=%@", romURL.lastPathComponent,
                   data.count, crc, header.title, header.serial ?? "none"))

        for (step, candidates) in candidateGroups(crc: crc, header: header, title: title) {
            log("artwork: step \(step) found \(candidates.count) candidate(s)")
            for entry in candidates.prefix(6) {
                if await download(entry, to: destination) {
                    log("artwork: matched by \(step): \(entry.system) / \(entry.name)")
                    return true
                }
            }
        }
        log("artwork: no artwork found for \(title)")
        return false
    }

    // MARK: Matching

    /// Candidate entries from each matching step, best first. Empty steps are skipped.
    private func candidateGroups(crc: UInt32, header: Header, title: String) -> [(String, [Entry])] {
        var groups: [(String, [Entry])] = []
        var tried = Set<String>()
        func add(_ step: String, _ found: [Entry], region: String? = nil) {
            // Everything with the same cleaned title is a fallback if one image is missing.
            var expanded: [Entry] = []
            for entry in found {
                expanded.append(entry)
                expanded.append(contentsOf: byKey[entry.key] ?? [])
            }
            let fresh = Self.rank(expanded, preferredRegion: region).filter { tried.insert($0.name + $0.system).inserted }
            if !fresh.isEmpty { groups.append((step, fresh)) }
        }

        // a. Exact file checksum.
        if let entry = byCRC?[crc] { add("CRC", [entry]) }

        // b. Cartridge serial, preferring the region its last letter names.
        if let serial = header.serial, let found = bySerial[serial] {
            add("serial", found, region: Self.region(forSerialLetter: serial.last))
        }

        // c. Cleaned title, from the file name and the header.
        let titles = [title, header.title].filter { !$0.isEmpty }
        for name in titles {
            let key = Self.cleanKey(name)
            if let found = byKey[key] { add("title", found) }
            let loose = Self.cleanKey(name, dropVersionWords: true)
            let looseMatches = entries.filter { Self.cleanKey($0.name, dropVersionWords: true) == loose }
            if !looseMatches.isEmpty { add("title", looseMatches) }
        }

        // d. Fuzzy word match.
        if groups.isEmpty {
            var best: (score: Double, entries: [Entry]) = (0, [])
            for name in titles {
                let tokens = Self.tokens(name)
                guard !tokens.isEmpty else { continue }
                for entry in entries {
                    let score = Double(tokens.intersection(entry.tokens).count) / Double(tokens.union(entry.tokens).count)
                    if score > best.score { best = (score, [entry]) } else if score == best.score { best.entries.append(entry) }
                }
            }
            if best.score >= 0.6 { add(String(format: "fuzzy (%.2f)", best.score), best.entries) }
        }
        return groups
    }

    private func download(_ entry: Entry, to destination: URL) async -> Bool {
        for url in Self.thumbnailURLs(for: entry) {
            let result = try? await session.data(from: url)
            let status = (result?.1 as? HTTPURLResponse)?.statusCode ?? -1
            log("artwork: GET \(url.absoluteString) -> \(status)")
            guard let data = result?.0, status == 200, UIImage(data: data) != nil else { continue }
            try? FileManager.default.createDirectory(at: destination.deletingLastPathComponent(),
                                                     withIntermediateDirectories: true)
            return (try? data.write(to: destination, options: .atomic)) != nil
        }
        return false
    }

    /// USA first, then USA+Europe, World, Europe, others; prototypes and the like last.
    private static func rank(_ list: [Entry], preferredRegion: String? = nil) -> [Entry] {
        func score(_ entry: Entry) -> Int {
            let name = entry.name
            var s: Int
            if let region = preferredRegion, name.contains("(\(region)") || name.contains(", \(region)") {
                s = -1
            } else if name.contains("(USA)") {
                s = 0
            } else if name.contains("(USA, Europe)") {
                s = 1
            } else if name.contains("(World)") {
                s = 2
            } else if name.contains("(Europe)") {
                s = 3
            } else {
                s = 4
            }
            let bad = ["Proto", "Beta", "Debug", "Demo", "Pirate", "Sample", "Unl"]
            if bad.contains(where: { name.contains("(\($0)") || name.contains(" \($0))") }) { s += 10 }
            return s
        }
        return list.enumerated().sorted { (score($0.element), $0.offset) < (score($1.element), $1.offset) }.map(\.element)
    }

    private static func region(forSerialLetter letter: Character?) -> String? {
        switch letter {
        case "E": return "USA"
        case "P": return "Europe"
        case "J": return "Japan"
        case "U": return "Australia"
        case "D": return "Germany"
        case "F": return "France"
        case "S": return "Spain"
        case "I": return "Italy"
        default: return nil
        }
    }

    // MARK: Title cleaning

    /// "Pokémon - Crystal Version (USA) [C][!]" becomes "pokemoncrystalversion".
    static func cleanKey(_ title: String, dropVersionWords: Bool = false) -> String {
        orderedTokens(title, dropVersionWords: dropVersionWords).joined()
    }

    private static func orderedTokens(_ title: String, dropVersionWords: Bool = false) -> [String] {
        let stripped = title.replacingOccurrences(of: #"\([^)]*\)|\[[^\]]*\]"#, with: " ", options: .regularExpression)
            .replacingOccurrences(of: "_", with: " ")
        let folded = stripped.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: nil).lowercased()
        var words = folded.components(separatedBy: CharacterSet.alphanumerics.inverted).filter { !$0.isEmpty }
        words.removeAll { $0 == "the" }
        if dropVersionWords { words.removeAll { $0 == "version" || $0 == "edition" } }
        return words
    }

    private static func tokens(_ title: String, dropVersionWords: Bool = false) -> Set<String> {
        Set(orderedTokens(title, dropVersionWords: dropVersionWords))
    }

    // MARK: Index

    private func loadIndexIfNeeded() async {
        guard byCRC == nil else { return }
        var crcs: [UInt32: Entry] = [:]
        var all: [Entry] = []
        for system in Self.systems {
            guard let text = await datFile(for: system) else { continue }
            for record in Self.parseDat(text) {
                let entry = Entry(name: record.name, system: system, serial: record.serial,
                                  key: Self.cleanKey(record.name), tokens: Self.tokens(record.name))
                crcs[record.crc] = entry
                all.append(entry)
                if let serial = record.serial { bySerial[serial, default: []].append(entry) }
                byKey[entry.key, default: []].append(entry)
            }
        }
        // Leave the index unset if nothing downloaded, so we try again next time.
        if !crcs.isEmpty {
            byCRC = crcs
            entries = all
        }
    }

    /// The No-Intro list for one console, cached for 30 days.
    private func datFile(for system: String) async -> String? {
        let cached = cacheFolder.appendingPathComponent("\(system).dat")
        if let attributes = try? FileManager.default.attributesOfItem(atPath: cached.path),
           let date = attributes[.modificationDate] as? Date,
           Date().timeIntervalSince(date) < 30 * 24 * 3600,
           let text = try? String(contentsOf: cached, encoding: .utf8) {
            return text
        }
        let escaped = system.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? system
        guard let url = URL(string: "https://raw.githubusercontent.com/libretro/libretro-database/master/metadat/no-intro/\(escaped).dat"),
              let (data, response) = try? await session.data(from: url),
              (response as? HTTPURLResponse)?.statusCode == 200,
              let text = String(data: data, encoding: .utf8) else {
            return try? String(contentsOf: cached, encoding: .utf8) // stale copy beats nothing
        }
        try? data.write(to: cached, options: .atomic)
        return text
    }

    struct DatRecord {
        let crc: UInt32
        let name: String
        let serial: String?
    }

    /// Pulls (crc, game name, serial) out of a clrmamepro-format .dat file.
    static func parseDat(_ text: String) -> [DatRecord] {
        var result: [DatRecord] = []
        var currentName: String?
        var currentSerial: String?
        text.enumerateLines { line, _ in
            let trimmed = line.trimmingCharacters(in: .whitespaces)
            if trimmed.hasPrefix("game (") {
                currentName = nil
                currentSerial = nil
            } else if trimmed.hasPrefix("name \""), let name = Self.quoted(in: trimmed) {
                currentName = name
            } else if trimmed.hasPrefix("serial \""), let serial = Self.quoted(in: trimmed) {
                currentSerial = serial
            } else if trimmed.hasPrefix("rom ("), let name = currentName,
                      let range = trimmed.range(of: " crc ") {
                let hex = trimmed[range.upperBound...].prefix(8)
                var serial = currentSerial
                if let s = trimmed.range(of: "serial \"") {
                    serial = String(trimmed[s.upperBound...].prefix { $0 != "\"" })
                }
                if let crc = UInt32(hex, radix: 16) {
                    result.append(DatRecord(crc: crc, name: name, serial: serial))
                }
            }
        }
        return result
    }

    private static func quoted(in line: String) -> String? {
        guard let first = line.firstIndex(of: "\""), let last = line.lastIndex(of: "\""), first < last else { return nil }
        return String(line[line.index(after: first)..<last])
    }

    private static func thumbnailURLs(for entry: Entry) -> [URL] {
        // libretro-thumbnails replaces these characters with "_" in file names.
        let unsafe = Set("&*/:`<>?\\|\"")
        let fileName = String(entry.name.map { unsafe.contains($0) ? "_" : $0 }) + ".png"
        let file = fileName.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? fileName
        let system = entry.system.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? entry.system
        let repo = entry.system.replacingOccurrences(of: " ", with: "_")
        // GitHub first: it has the full set; the libretro server often answers 404.
        return [
            URL(string: "https://raw.githubusercontent.com/libretro-thumbnails/\(repo)/master/Named_Boxarts/\(file)"),
            URL(string: "https://thumbnails.libretro.com/\(system)/Named_Boxarts/\(file)"),
        ].compactMap { $0 }
    }

    private func log(_ message: @autoclosure () -> String) {
        #if DEBUG
        print("[PocketPlay] \(message())")
        #endif
    }
}

/// Title and serial from a cartridge header (Game Boy, Game Boy Color or Game Boy Advance).
private struct Header {
    var title = ""
    var serial: String?

    init(_ data: Data) {
        func ascii(_ range: Range<Int>) -> String {
            guard data.count >= range.upperBound else { return "" }
            let bytes = data[data.startIndex + range.lowerBound ..< data.startIndex + range.upperBound]
            return String(bytes: bytes.prefix { $0 != 0 }, encoding: .ascii)?
                .trimmingCharacters(in: .whitespaces) ?? ""
        }
        func isCode(_ s: String) -> Bool {
            s.count == 4 && s.allSatisfy { ($0.isUppercase || $0.isNumber) && $0.isASCII }
        }
        // GBA: fixed value 0x96 at 0xB2.
        if data.count > 0xB2, data[data.startIndex + 0xB2] == 0x96 {
            title = ascii(0xA0..<0xAC)
            let code = ascii(0xAC..<0xB0)
            serial = isCode(code) ? code : nil
            return
        }
        // GB/GBC: colour-era carts keep a 4-letter code at 0x13F inside the title area.
        let code = ascii(0x13F..<0x143)
        if isCode(code), data.count > 0x143, data[data.startIndex + 0x143] & 0x80 != 0 {
            serial = code
            title = ascii(0x134..<0x13F)
        } else {
            title = ascii(0x134..<0x144)
        }
    }
}

/// Standard CRC-32 (the one No-Intro lists use).
enum CRC32 {
    private static let table: [UInt32] = (0..<256).map { i in
        var c = UInt32(i)
        for _ in 0..<8 { c = (c & 1) != 0 ? 0xEDB88320 ^ (c >> 1) : c >> 1 }
        return c
    }

    static func checksum(_ data: Data) -> UInt32 {
        var crc: UInt32 = 0xFFFFFFFF
        data.withUnsafeBytes { (bytes: UnsafeRawBufferPointer) in
            for byte in bytes {
                crc = table[Int((crc ^ UInt32(byte)) & 0xFF)] ^ (crc >> 8)
            }
        }
        return crc ^ 0xFFFFFFFF
    }
}
