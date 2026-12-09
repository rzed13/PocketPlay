// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// The kinds of cheat code each console's cheat devices used.
enum CheatFormat: String, Codable, CaseIterable, Identifiable {
    case gameShark, gameGenie, actionReplay, codeBreaker, proActionReplay

    var id: String { rawValue }

    var title: String {
        switch self {
        case .gameShark: return "GameShark"
        case .gameGenie: return "Game Genie"
        case .actionReplay: return "Action Replay"
        case .codeBreaker: return "CodeBreaker"
        case .proActionReplay: return "Pro Action Replay"
        }
    }

    static func formats(for platform: GamePlatform) -> [CheatFormat] {
        switch platform {
        case .gb, .gbc: return [.gameShark, .gameGenie]
        case .gba: return [.gameShark, .actionReplay, .codeBreaker]
        case .snes: return [.gameGenie, .proActionReplay]
        case .nds: return [.actionReplay]
        case .n3ds: return []
        }
    }

    /// What a code looks like, for the text field.
    func example(for platform: GamePlatform) -> String {
        switch (self, platform) {
        case (.gameShark, .gba): return "XXXXXXXX YYYYYYYY"
        case (.gameShark, _): return "01XXYYYY"
        case (.gameGenie, .snes): return "XXXX-XXXX"
        case (.gameGenie, _): return "XXX-XXX-XXX"
        case (.actionReplay, _): return "XXXXXXXX YYYYYYYY"
        case (.codeBreaker, _): return "XXXXXXXX YYYY"
        case (.proActionReplay, _): return "XXXXXXXX"
        }
    }
}

/// One cheat: a name, its codes (a line each) and whether it's on.
struct Cheat: Codable, Identifiable, Equatable {
    var id = UUID()
    var name: String
    var code: String
    var format: CheatFormat
    var enabled = true
}

/// Reading cheat codes: checks them, tidies them, and turns them into what the
/// core takes (see emu_set_cheats).
enum CheatParser {
    enum Problem: LocalizedError, Equatable {
        case empty
        case badLine(String)

        var errorDescription: String? {
            switch self {
            case .empty: return "Enter a code."
            case .badLine(let line): return "\u{201C}\(line)\u{201D} isn't a code of this kind."
            }
        }
    }

    /// The code's lines, upper-cased and spaced the usual way, or why it can't be read.
    static func normalize(_ code: String, format: CheatFormat, platform: GamePlatform) -> Result<[String], Problem> {
        // The keyboard's smart punctuation turns "-" into a dash.
        let code = code.replacingOccurrences(of: "\u{2013}", with: "-").replacingOccurrences(of: "\u{2014}", with: "-")
            .replacingOccurrences(of: "\u{2212}", with: "-")
        let lines = code.uppercased().split(whereSeparator: \.isNewline)
            .map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        guard !lines.isEmpty else { return .failure(.empty) }
        var out: [String] = []
        for line in lines {
            let hex = line.filter(\.isHexDigit)
            // Tabs and other spaces from pasted web pages count as spaces.
            let onlyHexAndSeparators = line.allSatisfy { $0.isHexDigit || $0.isWhitespace || $0 == "-" || $0 == ":" }
            guard onlyHexAndSeparators else { return .failure(.badLine(String(line))) }
            switch (format, platform) {
            case (.gameShark, .gb), (.gameShark, .gbc):
                guard hex.count == 8 else { return .failure(.badLine(line)) }
                out.append(hex)
            case (.gameGenie, .gb), (.gameGenie, .gbc):
                guard hex.count == 6 || hex.count == 9 else { return .failure(.badLine(line)) }
                let chars = Array(hex)
                out.append(stride(from: 0, to: chars.count, by: 3).map { String(chars[$0..<$0 + 3]) }.joined(separator: "-"))
            case (.gameShark, .gba), (.actionReplay, .gba), (.actionReplay, .nds):
                // Codes come as 8+8 digits; any number of them on a line.
                guard hex.count % 16 == 0 else { return .failure(.badLine(line)) }
                let chars = Array(hex)
                for at in stride(from: 0, to: chars.count, by: 16) {
                    out.append(String(chars[at..<at + 8]) + " " + String(chars[at + 8..<at + 16]))
                }
            case (.codeBreaker, .gba):
                guard hex.count == 12 else { return .failure(.badLine(line)) }
                out.append(String(hex.prefix(8)) + " " + String(hex.suffix(4)))
            case (.gameGenie, .snes):
                guard hex.count == 8, snesGameGenie(hex) != nil else { return .failure(.badLine(line)) }
                out.append(String(hex.prefix(4)) + "-" + String(hex.suffix(4)))
            case (.proActionReplay, .snes):
                guard hex.count == 8 else { return .failure(.badLine(line)) }
                out.append(hex)
            default:
                return .failure(.badLine(line))
            }
        }
        return .success(out)
    }

    /// The text handed to the core for one cheat (nil if it can't be read).
    static func coreCode(for cheat: Cheat, platform: GamePlatform) -> String? {
        guard case .success(let lines) = normalize(cheat.code, format: cheat.format, platform: platform) else { return nil }
        switch (cheat.format, platform) {
        case (.gameGenie, .snes):
            return lines.compactMap { line in
                snesGameGenie(line.filter(\.isHexDigit)).map { String(format: "%06x=%02x", $0.address, $0.value) }
            }.joined(separator: "\n")
        case (.proActionReplay, .snes):
            return lines.map { line in
                let value = UInt32(line, radix: 16) ?? 0
                return String(format: "%06x=%02x", value >> 8, value & 0xFF)
            }.joined(separator: "\n")
        default:
            return lines.joined(separator: "\n")
        }
    }

    /// Decodes an SNES Game Genie code (8 characters of its own hex alphabet)
    /// into the address and value it patches.
    static func snesGameGenie(_ code: String) -> (address: UInt32, value: UInt8)? {
        let alphabet = Array("DF4709156BC8A23E")
        let nibbles = code.uppercased().compactMap { alphabet.firstIndex(of: $0) }
        guard nibbles.count == 8 else { return nil }
        let value = UInt8(nibbles[0] << 4 | nibbles[1])
        var raw: UInt32 = 0
        for nibble in nibbles[2...] { raw = raw << 4 | UInt32(nibble) }
        // The address's bits, shuffled the way the Game Genie stores them.
        let address = ((raw & 0x003C00) << 10) | ((raw & 0x00003C) << 14) | ((raw & 0xF00000) >> 8)
            | ((raw & 0x000003) << 10) | ((raw & 0x00C000) >> 6) | ((raw & 0x0F0000) >> 12) | ((raw & 0x0003C0) >> 6)
        return (address, value)
    }
}

/// A game's cheats: cheats.json beside its save states (and synced with them).
final class CheatStore {
    static let fileName = "cheats.json"
    let url: URL

    init(statesFolder: URL) {
        url = statesFolder.appendingPathComponent(Self.fileName)
    }

    func load() -> [Cheat] {
        (try? Data(contentsOf: url)).flatMap { try? JSONDecoder().decode([Cheat].self, from: $0) } ?? []
    }

    func save(_ cheats: [Cheat]) {
        try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        try? encoder.encode(cheats).write(to: url, options: .atomic)
    }

    /// Hands the enabled cheats to the running game.
    static func apply(_ cheats: [Cheat], to session: EmulatorSession) {
        let platform = session.game.platform
        let codes = cheats.filter(\.enabled).compactMap { CheatParser.coreCode(for: $0, platform: platform) }
        session.perform { core in
            guard !codes.isEmpty else { return emu_set_cheats(core, nil, 0, nil) }
            var pointers = codes.map { strdup($0) }
            defer { pointers.forEach { free($0) } }
            pointers.withUnsafeMutableBufferPointer { buffer in
                buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
                    emu_set_cheats(core, $0, codes.count, nil)
                }
            }
        }
    }
}
