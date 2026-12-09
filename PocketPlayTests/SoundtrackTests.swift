// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
@testable import PocketPlay

/// The soundtrack player, with test files of our own (Fixtures/music/make-music.py):
/// "Test Tones.gbs" (Game Boy: 128 Hz, then 256 Hz) and the "Test Tones" GSF rip
/// (GBA: a .gsflib and two .minigsf tracks at 256 Hz and 512 Hz, five seconds each),
/// and "Test Tones SNES" (two .spc files, 500 Hz and 1000 Hz).
@MainActor
final class SoundtrackTests: XCTestCase {
    private var music: URL!

    override func setUpWithError() throws {
        music = FileManager.default.temporaryDirectory.appendingPathComponent("Music-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: music, withIntermediateDirectories: true)
        let bundle = Bundle(for: Self.self)
        try FileManager.default.copyItem(at: try XCTUnwrap(bundle.url(forResource: "Test Tones", withExtension: "gbs")),
                                         to: music.appendingPathComponent("Test Tones.gbs"))
        try FileManager.default.copyItem(at: try XCTUnwrap(bundle.url(forResource: "Test Tones", withExtension: nil)),
                                         to: music.appendingPathComponent("Test Tones"))
        try FileManager.default.copyItem(at: try XCTUnwrap(bundle.url(forResource: "Test Tones SNES", withExtension: nil)),
                                         to: music.appendingPathComponent("Test Tones SNES"))
    }

    override func tearDownWithError() throws {
        SoundtrackPlayer.shared.stop()
        try? FileManager.default.removeItem(at: music)
    }

    /// The pitch of a second of a track, counted from its zero crossings.
    private func pitch(_ source: TrackSource) -> Double {
        var samples = [Int16](repeating: 0, count: 48000 * 2)
        samples.withUnsafeMutableBufferPointer { source.render($0.baseAddress!, frames: 4800) }   // settle
        samples.withUnsafeMutableBufferPointer { source.render($0.baseAddress!, frames: 48000) }
        let left = stride(from: 0, to: samples.count, by: 2).map { Double(samples[$0]) }
        let mean = left.reduce(0, +) / Double(left.count)
        var crossings = 0
        for i in 1..<left.count where (left[i - 1] - mean < 0) != (left[i] - mean < 0) { crossings += 1 }
        return Double(crossings) / 2
    }

    /// The simulator plays through the Mac's speakers: tests must never be heard.
    func testTestsAreSilent() {
        XCTAssertTrue(AudioOutput.isSilenced)
    }

    func testCatalogueFindsEverySoundtrack() throws {
        let all = SoundtrackCatalogue.scan(music)
        XCTAssertEqual(all.count, 3)
        let gb = try XCTUnwrap(all.first { $0.console == "GB" })
        XCTAssertEqual(gb.title, "Test Tones")
        XCTAssertEqual(gb.artist, "PocketPlay")
        XCTAssertEqual(gb.tracks.map(\.title), ["Track 1", "Track 2"])
        let gba = try XCTUnwrap(all.first { $0.console == "GBA" })
        XCTAssertEqual(gba.title, "Test Tones")
        XCTAssertEqual(gba.tracks.map(\.title), ["Low", "High"], "tracks by file name, titled from their tags")
        XCTAssertEqual(gba.tracks.first?.length, 5)
        XCTAssertEqual(gba.tracks.first?.fade, 1)
    }

    func testGameBoyTracksPlayTheirOwnTones() throws {
        let gb = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "GB" })
        XCTAssertEqual(pitch(try TrackSources.make(gb.tracks[0])), 128, accuracy: 3)
        XCTAssertEqual(pitch(try TrackSources.make(gb.tracks[1])), 256, accuracy: 3)
    }

    func testGBARipPlaysThroughItsLibrary() throws {
        let gba = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "GBA" })
        XCTAssertEqual(pitch(try TrackSources.make(gba.tracks[0])), 256, accuracy: 4)
        XCTAssertEqual(pitch(try TrackSources.make(gba.tracks[1])), 512, accuracy: 6)
    }

    func testSNESTracksPlayFromTheirSPCFiles() throws {
        let snes = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "SNES" })
        XCTAssertEqual(snes.title, "Test Tones SNES", "the game's name from the ID666 tags")
        XCTAssertEqual(snes.artist, "PocketPlay")
        XCTAssertEqual(snes.tracks.map(\.title), ["Low", "High"])
        XCTAssertEqual(snes.tracks.first?.length, 5)
        XCTAssertEqual(snes.tracks.first?.fade, 1)
        XCTAssertEqual(pitch(try TrackSources.make(snes.tracks[0])), 500, accuracy: 8)
        XCTAssertEqual(pitch(try TrackSources.make(snes.tracks[1])), 1000, accuracy: 15)
    }

    func testNotAnSPCFileIsRefused() throws {
        let bad = music.appendingPathComponent("Test Tones SNES/03 Broken.spc")
        try Data(repeating: 0, count: 100).write(to: bad)
        let snes = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "SNES" })
        let broken = try XCTUnwrap(snes.tracks.first { $0.title == "03 Broken" })
        XCTAssertThrowsError(try TrackSources.make(broken))
    }

    func testMissingLibraryIsExplained() throws {
        try FileManager.default.removeItem(at: music.appendingPathComponent("Test Tones/tones.gsflib"))
        let gba = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "GBA" })
        XCTAssertThrowsError(try TrackSources.make(gba.tracks[0])) { error in
            XCTAssertTrue(error.localizedDescription.contains("tones.gsflib"))
        }
    }

    func testLengthsAndFades() {
        XCTAssertEqual(PSFFile.seconds("2:30.5"), 150.5)
        XCTAssertEqual(PSFFile.seconds("1:02:03"), 3723)
        XCTAssertEqual(PSFFile.seconds("10"), 10)
        XCTAssertNil(PSFFile.seconds("soon"))
        XCTAssertEqual(SoundtrackSettings.gain(at: 4, length: 5, fade: 2), 1)
        XCTAssertEqual(SoundtrackSettings.gain(at: 6, length: 5, fade: 2), 0.5)
        XCTAssertEqual(SoundtrackSettings.gain(at: 7.5, length: 5, fade: 2), 0)
        XCTAssertEqual(SoundtrackSettings.gain(at: 999, length: nil, fade: 2), 1, "repeating: never fades")
        let track = SoundtrackTrack(id: "t", number: 1, title: "T", length: nil, fade: nil, source: .gsf(music))
        XCTAssertEqual(SoundtrackSettings.timing(of: track, loop: false).length, SoundtrackSettings.defaultLength)
        XCTAssertNil(SoundtrackSettings.timing(of: track, loop: true).length)
    }

    func testPlayerPlaysPausesAndMovesOn() throws {
        let gba = try XCTUnwrap(SoundtrackCatalogue.scan(music).first { $0.console == "GBA" })
        let player = SoundtrackPlayer.shared
        player.play(gba, track: 0)
        XCTAssertTrue(player.isPlaying)
        XCTAssertNil(player.error)
        let advanced = expectation(description: "played some")
        Task { @MainActor in
            while player.elapsed < 0.5 { try? await Task.sleep(nanoseconds: 50_000_000) }
            advanced.fulfill()
        }
        wait(for: [advanced], timeout: 5)
        player.pause()
        XCTAssertFalse(player.isPlaying)
        player.next()
        XCTAssertEqual(player.track?.title, "High")
        XCTAssertTrue(player.isPlaying)
        // The last track's end: the player stops (5 s and a 1 s fade).
        let ended = expectation(description: "ended")
        Task { @MainActor in
            while player.soundtrack != nil { try? await Task.sleep(nanoseconds: 100_000_000) }
            ended.fulfill()
        }
        wait(for: [ended], timeout: 12)
    }
}
