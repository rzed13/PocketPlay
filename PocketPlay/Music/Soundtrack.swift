// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// One track of a soundtrack.
struct SoundtrackTrack: Identifiable, Hashable {
    enum Source: Hashable {
        /// A track of a .gbs file, counted from 0.
        case gbs(URL, Int)
        /// A .gsf or .minigsf file.
        case gsf(URL)
        /// A .spc file.
        case spc(URL)
    }

    var id: String
    var number: Int
    var title: String
    /// From the file's tags, when it has them (GSF); otherwise Settings' default.
    var length: Double?
    var fade: Double?
    var source: Source
}

/// A game's soundtrack: a .gbs file, a folder of .minigsf files and their
/// .gsflib, or a folder of .spc files.
struct Soundtrack: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String?
    /// "GB", "GBA" or "SNES".
    var console: String
    var tracks: [SoundtrackTrack]
}

/// Files › PocketPlay › Music: the soundtrack files the player imports or drops in there.
enum SoundtrackCatalogue {
    static let extensions: Set<String> = ["gbs", "gsf", "minigsf", "spc"]

    static func folder(in documents: URL) -> URL {
        documents.appendingPathComponent("Music", isDirectory: true)
    }

    /// Every soundtrack in `folder` and the folders inside it, by title.
    static func scan(_ folder: URL) -> [Soundtrack] {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        guard let walker = FileManager.default.enumerator(at: folder, includingPropertiesForKeys: nil) else { return [] }
        var soundtracks: [Soundtrack] = []
        var gsfByFolder: [URL: [URL]] = [:]
        var spcByFolder: [URL: [URL]] = [:]
        for case let url as URL in walker {
            switch url.pathExtension.lowercased() {
            case "gbs": if let soundtrack = gbs(url) { soundtracks.append(soundtrack) }
            case "gsf", "minigsf": gsfByFolder[url.deletingLastPathComponent().standardizedFileURL, default: []].append(url)
            case "spc": spcByFolder[url.deletingLastPathComponent().standardizedFileURL, default: []].append(url)
            default: break
            }
        }
        for (dir, files) in gsfByFolder {
            soundtracks.append(gsf(folder: dir, files: files))
        }
        for (dir, files) in spcByFolder {
            soundtracks.append(spc(folder: dir, files: files))
        }
        return soundtracks.sorted { $0.title.localizedCaseInsensitiveCompare($1.title) == .orderedAscending }
    }

    static func gbs(_ url: URL) -> Soundtrack? {
        guard let data = try? Data(contentsOf: url) else { return nil }
        var info = GBSInfo()
        let player = data.withUnsafeBytes { gbs_open($0.bindMemory(to: UInt8.self).baseAddress, data.count, 48000, &info) }
        guard let player else { return nil }
        gbs_close(player)
        let title = string(&info.title) ?? url.deletingPathExtension().lastPathComponent
        let count = Int(info.track_count)
        let tracks = (0..<count).map { index in
            SoundtrackTrack(id: "\(url.path)#\(index)", number: index + 1, title: "Track \(index + 1)",
                            length: nil, fade: nil, source: .gbs(url, index))
        }
        // The file's first track first, then the rest in order.
        let first = min(Int(info.first_track), max(count - 1, 0))
        return Soundtrack(id: url.path, title: title, artist: string(&info.author), console: "GB",
                          tracks: Array(tracks[first...] + tracks[..<first]))
    }

    static func gsf(folder: URL, files: [URL]) -> Soundtrack {
        let sorted = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var game: String?, artist: String?
        let tracks = sorted.enumerated().map { index, url -> SoundtrackTrack in
            let file = try? PSFFile(url: url)
            game = game ?? file?.tags["game"]
            artist = artist ?? file?.tags["artist"]
            return SoundtrackTrack(id: url.path, number: index + 1,
                                   title: file?.title ?? url.deletingPathExtension().lastPathComponent,
                                   length: file?.length, fade: file?.fade, source: .gsf(url))
        }
        return Soundtrack(id: folder.path, title: game ?? folder.lastPathComponent, artist: artist, console: "GBA", tracks: tracks)
    }

    static func spc(folder: URL, files: [URL]) -> Soundtrack {
        let sorted = files.sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
        var game: String?, artist: String?
        let tracks = sorted.enumerated().map { index, url -> SoundtrackTrack in
            let tags = (try? Data(contentsOf: url)).flatMap(SPCTags.init)
            game = game ?? tags?.game
            artist = artist ?? tags?.artist
            return SoundtrackTrack(id: url.path, number: index + 1,
                                   title: tags?.title ?? url.deletingPathExtension().lastPathComponent,
                                   length: tags?.length, fade: tags?.fade, source: .spc(url))
        }
        return Soundtrack(id: folder.path, title: game ?? folder.lastPathComponent, artist: artist, console: "SNES", tracks: tracks)
    }

    private static func string<T>(_ tuple: inout T) -> String? {
        let text = withUnsafeBytes(of: &tuple) { raw in
            String(decoding: raw.prefix { $0 != 0 }, as: UTF8.self)
        }.trimmingCharacters(in: .whitespaces)
        return text.isEmpty || text == "<?>" ? nil : text
    }
}

/// Makes a track's sound, a block at a time. Used on one thread at a time.
protocol TrackSource: AnyObject {
    /// Fills `out` with `frames` stereo frames at 48 kHz.
    func render(_ out: UnsafeMutablePointer<Int16>, frames: Int)
}

enum TrackSources {
    static func make(_ track: SoundtrackTrack) throws -> TrackSource {
        switch track.source {
        case .gbs(let url, let index): return try GBSSource(url: url, track: index)
        case .gsf(let url): return try GSFSource(url: url)
        case .spc(let url): return try SPCSource(url: url)
        }
    }
}

final class GBSSource: TrackSource {
    private let player: OpaquePointer

    init(url: URL, track: Int) throws {
        let data = try Data(contentsOf: url)
        guard let player = data.withUnsafeBytes({ gbs_open($0.bindMemory(to: UInt8.self).baseAddress, data.count, 48000, nil) })
        else { throw PSFFile.PSFError.notPSF }
        self.player = player
        gbs_start_track(player, UInt32(track))
    }

    deinit { gbs_close(player) }

    func render(_ out: UnsafeMutablePointer<Int16>, frames: Int) { gbs_render(player, out, frames) }
}

/// A GBA rip played on mGBA: the rip's program laid out as a cartridge.
final class GSFSource: TrackSource {
    private let core: OpaquePointer
    private let romURL: URL
    private var pending = [Int16]()
    private var scratch = [Int16](repeating: 0, count: 8192)

    init(url: URL) throws {
        let rom = try PSFFile.gbaROM(for: url)
        romURL = FileManager.default.temporaryDirectory.appendingPathComponent("track-\(UUID().uuidString).gba")
        try rom.write(to: romURL)
        var message = [CChar](repeating: 0, count: 256)
        guard let core = emu_create_with_core(EmulationCore.mgba.kind, romURL.path, nil, nil, 48000, &message, 256) else {
            try? FileManager.default.removeItem(at: romURL)
            throw PSFFile.PSFError.damaged
        }
        self.core = core
    }

    deinit {
        emu_destroy(core)
        try? FileManager.default.removeItem(at: romURL)
    }

    func render(_ out: UnsafeMutablePointer<Int16>, frames: Int) {
        var guardFrames = 0
        while pending.count < frames * 2 && guardFrames < 120 {
            emu_run_frame(core)
            guardFrames += 1
            scratch.withUnsafeMutableBufferPointer { buffer in
                while case let got = emu_read_audio(core, buffer.baseAddress, buffer.count / 2), got > 0 {
                    pending.append(contentsOf: buffer[0..<(Int(got) * 2)])
                }
            }
        }
        let n = min(pending.count, frames * 2)
        pending.withUnsafeBufferPointer { out.update(from: $0.baseAddress!, count: n) }
        if n < frames * 2 { (out + n).update(repeating: 0, count: frames * 2 - n) }
        pending.removeFirst(n)
    }
}

final class SPCSource: TrackSource {
    private let player: OpaquePointer

    init(url: URL) throws {
        let data = try Data(contentsOf: url)
        guard let player = data.withUnsafeBytes({ spc_open($0.bindMemory(to: UInt8.self).baseAddress, data.count, 48000) })
        else { throw SPCTags.SPCError.notSPC }
        self.player = player
    }

    deinit { spc_close(player) }

    func render(_ out: UnsafeMutablePointer<Int16>, frames: Int) { spc_render(player, out, frames) }
}

/// An .spc file's ID666 tags (the text form, which nearly every rip uses).
struct SPCTags {
    enum SPCError: LocalizedError {
        case notSPC
        var errorDescription: String? { "This isn't an SPC sound file." }
    }

    var title: String?
    var game: String?
    var artist: String?
    /// Seconds before the fade, and the fade's own length.
    var length: Double?
    var fade: Double?

    init?(data: Data) {
        let bytes = [UInt8](data)
        guard bytes.count >= 0x100, String(decoding: bytes[0..<27], as: UTF8.self) == "SNES-SPC700 Sound File Data",
              bytes[0x23] == 26 else { return nil }
        func text(_ at: Int, _ length: Int) -> String? {
            let field = bytes[at..<(at + length)].prefix { $0 != 0 }
            let value = String(decoding: field, as: UTF8.self).trimmingCharacters(in: .whitespacesAndNewlines)
            return value.isEmpty ? nil : value
        }
        title = text(0x2E, 32)
        game = text(0x4E, 32)
        artist = text(0xB1, 32)
        // Text tags write the length as up to 3 digits of seconds and the fade as up to 5 of milliseconds.
        if let seconds = text(0xA9, 3).flatMap(Double.init), seconds > 0 { length = seconds }
        if let ms = text(0xAC, 5).flatMap(Double.init) { fade = ms / 1000 }
    }
}
