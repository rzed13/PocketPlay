// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// Core choice, the SameBoy backend, shared battery saves and save-state tags.
/// The test cartridge is generated here: a few bytes of our own code, no game.
final class CoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A 32 KB cartridge with an MBC3 clock and 32 KB of battery RAM (the same
    /// hardware as clock-based games). It writes 5A C3 to the start of RAM, then loops.
    private func makeROM(color: Bool = false) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom.replaceSubrange(0x100..<0x104, with: [0x00, 0xC3, 0x50, 0x01])        // nop; jp $0150
        rom.replaceSubrange(0x104..<0x108, with: [0xCE, 0xED, 0x66, 0x66])        // cartridge ID bytes cores check
        rom.replaceSubrange(0x134..<0x13C, with: Array("PPTEST".utf8) + [0, 0])
        rom[0x143] = color ? 0x80 : 0x00
        rom[0x147] = 0x10   // MBC3 + clock + RAM + battery
        rom[0x148] = 0x00   // 32 KB ROM
        rom[0x149] = 0x03   // 32 KB RAM
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        let program: [UInt8] = [
            0x3E, 0x0A, 0xEA, 0x00, 0x00,   // ld a,$0A; ld ($0000),a   enable RAM
            0xAF, 0xEA, 0x00, 0x40,         // xor a; ld ($4000),a      RAM bank 0
            0x21, 0x00, 0xA0,               // ld hl,$A000
            0x36, 0x5A, 0x23, 0x36, 0xC3,   // ld (hl),$5A; inc hl; ld (hl),$C3
            0x18, 0xFE,                     // jr @
        ]
        rom.replaceSubrange(0x150..<(0x150 + program.count), with: program)
        let url = folder.appendingPathComponent(color ? "test.gbc" : "test.gb")
        try Data(rom).write(to: url)
        return url
    }

    private func create(_ core: EmulationCore, rom: URL, save: URL) throws -> OpaquePointer {
        var message = [CChar](repeating: 0, count: 256)
        let emu = emu_create_with_core(core.kind, rom.path, save.path, EmulationCore.bootROMFolder?.path,
                                       48000, &message, message.count)
        return try XCTUnwrap(emu, String(cString: message))
    }

    // MARK: Palettes

    /// The middle pixel of the frame as (r, g, b), whichever byte order the core uses.
    private func middlePixel(_ emu: OpaquePointer) -> [Int] {
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(emu, &width, &height)
        let pixel = emu_framebuffer(emu)[Int(height / 2) * emu_video_stride(emu) + Int(width / 2)]
        return [Int(pixel & 0xFF), Int((pixel >> 8) & 0xFF), Int((pixel >> 16) & 0xFF)]
    }

    private func matches(_ pixel: [Int], _ rgb: UInt32) -> Bool {
        let want = [Int((rgb >> 16) & 0xFF), Int((rgb >> 8) & 0xFF), Int(rgb & 0xFF)]
        let close = { (a: [Int]) in zip(a, want).allSatisfy { abs($0 - $1) <= 12 } }
        return close(pixel) || close(pixel.reversed())
    }

    /// The blank test screen is the lightest shade: it takes the palette's first colour
    /// in both cores, straight away while running, and goes back to grey for Auto.
    func testPaletteColoursOriginalGameBoyGamesInBothCores() throws {
        let rom = try makeROM()
        for core in [EmulationCore.mgba, .sameboy] {
            let emu = try create(core, rom: rom, save: folder.appendingPathComponent("\(core).sav"))
            defer { emu_destroy(emu) }
            for _ in 0..<400 { emu_run_frame(emu) }   // past any startup logo
            GBPalette.peaSoup.apply(to: emu)
            for _ in 0..<2 { emu_run_frame(emu) }
            XCTAssertTrue(matches(middlePixel(emu), GBPalette.peaSoup.colors[0]), "\(core): \(middlePixel(emu))")
            GBPalette.auto.apply(to: emu)
            for _ in 0..<2 { emu_run_frame(emu) }
            XCTAssertTrue(matches(middlePixel(emu), 0xFFFFFF), "\(core) auto: \(middlePixel(emu))")
        }
    }

    func testPaletteList() {
        XCTAssertEqual(GBPalette.allCases.first, .auto)
        for palette in GBPalette.allCases {
            XCTAssertEqual(palette.colors.count, 4, palette.title)
            XCTAssertFalse(palette.title.isEmpty)
        }
        XCTAssertEqual(GBPalette.ocean.color(forShade: 255), GBPalette.ocean.colors[0])
        XCTAssertEqual(GBPalette.ocean.color(forShade: 0), GBPalette.ocean.colors[3])
        XCTAssertEqual(GBPalette.ocean.color(forShade: 100), GBPalette.ocean.colors[2])
        XCTAssertEqual(Set(GBPalette.allCases.map(\.title)).count, GBPalette.allCases.count)
    }

    // MARK: Core choice

    func testCoreSettingDefaultsToMGBAAndGBAStaysMGBA() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "CoreTests-\(UUID())"))
        XCTAssertEqual(CoreSetting.core(for: .gb, defaults: defaults), .mgba)
        XCTAssertEqual(CoreSetting.core(for: .gbc, defaults: defaults), .mgba)
        CoreSetting.set(.sameboy, for: .gb, defaults: defaults)
        CoreSetting.set(.sameboy, for: .gba, defaults: defaults)   // not allowed
        XCTAssertEqual(CoreSetting.core(for: .gb, defaults: defaults), .sameboy)
        XCTAssertEqual(CoreSetting.core(for: .gbc, defaults: defaults), .mgba)
        XCTAssertEqual(CoreSetting.core(for: .gba, defaults: defaults), .mgba)
        defaults.set("sameboy", forKey: CoreSetting.key(for: .gba))
        XCTAssertEqual(CoreSetting.core(for: .gba, defaults: defaults), .mgba)
    }

    func testCoreNamesAndVersions() {
        XCTAssertEqual(EmulationCore.mgba.name, "mGBA")
        XCTAssertEqual(EmulationCore.mgba.version, "0.10.5")
        XCTAssertEqual(EmulationCore.sameboy.name, "SameBoy")
        XCTAssertEqual(EmulationCore.sameboy.version, "1.0.5")
        XCTAssertNotNil(EmulationCore.bootROMFolder)
        for rom in ["dmg_boot", "cgb_boot"] {
            XCTAssertTrue(FileManager.default.fileExists(
                atPath: EmulationCore.bootROMFolder!.appendingPathComponent("\(rom).bin").path), rom)
        }
    }

    func testSwitchingCoresRunsTheChosenOne() throws {
        let rom = try makeROM(color: true)
        for core in EmulationCore.allCases {
            let emu = try create(core, rom: rom, save: folder.appendingPathComponent("\(core).sav"))
            XCTAssertEqual(emu_core_kind(emu), core.kind)
            XCTAssertEqual(emu_platform(emu), EmuPlatformGB)
            var width: UInt32 = 0, height: UInt32 = 0
            emu_video_size(emu, &width, &height)
            XCTAssertEqual(width, 160)
            XCTAssertEqual(height, 144)
            XCTAssertEqual(emu_frames_per_second(emu), 59.73, accuracy: 0.1)
            emu_destroy(emu)
        }
    }

    // MARK: SameBoy

    func testSameBoyRunsAndMakes48kHzAudio() throws {
        let rom = try makeROM()
        let emu = try create(.sameboy, rom: rom, save: folder.appendingPathComponent("a.sav"))
        defer { emu_destroy(emu) }
        var buffer = [Int16](repeating: 0, count: 8192)
        for _ in 0..<60 { emu_run_frame(emu); _ = emu_read_audio(emu, &buffer, 4096) }
        var frames = 0
        for _ in 0..<60 {
            emu_run_frame(emu)
            frames += emu_read_audio(emu, &buffer, 4096)
        }
        // One second of game time at 48 kHz.
        XCTAssertEqual(Double(frames), 48000 * 60 / 59.73, accuracy: 600)
        var title = [CChar](repeating: 0, count: 32)
        emu_game_title(emu, &title, title.count)
        XCTAssertEqual(String(cString: title), "PPTEST")
    }

    /// Clock games (like those with an MBC3 clock) keep both their save and their
    /// clock when moved between cores: both write cartridge RAM then the same
    /// 48-byte clock record.
    func testBatterySaveWithClockMovesBetweenCores() throws {
        let rom = try makeROM()
        let save = folder.appendingPathComponent("clock.sav")

        let sameBoy = try create(.sameboy, rom: rom, save: save)
        for _ in 0..<300 { emu_run_frame(sameBoy) }
        XCTAssertTrue(emu_flush_save(sameBoy))
        emu_destroy(sameBoy)
        var data = try Data(contentsOf: save)
        XCTAssertEqual(data.count, 0x8000 + 48)
        XCTAssertEqual(Array(data.prefix(2)), [0x5A, 0xC3])
        let now = UInt64(Date().timeIntervalSince1970)
        XCTAssertEqual(Double(Self.clockStamp(data)), Double(now), accuracy: 5)

        // mGBA reads it, keeps the RAM and writes the clock record back in the same layout.
        let mgba = try create(.mgba, rom: rom, save: save)
        for _ in 0..<5 { emu_run_frame(mgba) }
        emu_destroy(mgba)
        data = try Data(contentsOf: save)
        XCTAssertEqual(data.count, 0x8000 + 48)
        XCTAssertEqual(Array(data.prefix(2)), [0x5A, 0xC3])
        XCTAssertEqual(Double(Self.clockStamp(data)), Double(now), accuracy: 5)

        // And SameBoy reads mGBA's file back.
        let again = try create(.sameboy, rom: rom, save: save)
        XCTAssertTrue(emu_flush_save(again))
        emu_destroy(again)
        data = try Data(contentsOf: save)
        XCTAssertEqual(Array(data.prefix(2)), [0x5A, 0xC3])
        XCTAssertEqual(data.count, 0x8000 + 48)
    }

    /// The clock record's timestamp: little-endian 64-bit seconds at its end.
    private static func clockStamp(_ save: Data) -> UInt64 {
        let bytes = Array(save.suffix(8))
        return bytes.enumerated().reduce(0) { $0 | UInt64($1.element) << (8 * UInt64($1.offset)) }
    }

    func testSameBoyStatesRoundTripAndRejectMGBAStates() throws {
        let rom = try makeROM(color: true)
        let sameBoy = try create(.sameboy, rom: rom, save: folder.appendingPathComponent("s.sav"))
        defer { emu_destroy(sameBoy) }
        for _ in 0..<30 { emu_run_frame(sameBoy) }
        let sbState = folder.appendingPathComponent("sb.ss")
        XCTAssertTrue(emu_save_state(sameBoy, sbState.path))
        XCTAssertTrue(emu_load_state(sameBoy, sbState.path))

        let mgba = try create(.mgba, rom: rom, save: folder.appendingPathComponent("m.sav"))
        defer { emu_destroy(mgba) }
        for _ in 0..<30 { emu_run_frame(mgba) }
        let mgbaState = folder.appendingPathComponent("mgba.ss")
        XCTAssertTrue(emu_save_state(mgba, mgbaState.path))
        XCTAssertFalse(emu_load_state(sameBoy, mgbaState.path))
        XCTAssertFalse(emu_load_state(mgba, sbState.path))
    }

    /// A state is written beside the slot and renamed over it, so the old
    /// state survives until the new one is complete. Both cores.
    func testStatesAreWrittenAtomically() throws {
        let rom = try makeROM(color: true)
        for core in [EmulationCore.mgba, .sameboy] {
            let emu = try create(core, rom: rom, save: folder.appendingPathComponent("\(core).sav"))
            defer { emu_destroy(emu) }
            for _ in 0..<10 { emu_run_frame(emu) }
            let slot = folder.appendingPathComponent("\(core).ss")
            try Data("old".utf8).write(to: slot)
            let before = try FileManager.default.attributesOfItem(atPath: slot.path)[.systemFileNumber] as? Int
            XCTAssertTrue(emu_save_state(emu, slot.path), "\(core)")
            let after = try FileManager.default.attributesOfItem(atPath: slot.path)[.systemFileNumber] as? Int
            XCTAssertNotEqual(before, after, "\(core): a new file replaced the slot, not an in-place rewrite")
            XCTAssertFalse(FileManager.default.fileExists(atPath: slot.path + ".write"), "\(core): no temp file left")
            XCTAssertTrue(emu_load_state(emu, slot.path), "\(core)")
            // A slot in a folder that isn't there fails cleanly and leaves nothing behind.
            let missing = folder.appendingPathComponent("nope/\(core).ss")
            XCTAssertFalse(emu_save_state(emu, missing.path), "\(core)")
        }
    }

    // MARK: Sessions

    private func makeSession() throws -> EmulatorSession {
        let rom = try makeROM()
        let game = Game(id: UUID(), title: "Test", platform: .gb, romFileName: rom.lastPathComponent,
                        dateAdded: Date(), lastPlayed: nil)
        let session = try EmulatorSession(game: game, romURL: rom, saveURL: folder.appendingPathComponent("t.sav"))
        session.audio.isMuted = true
        return session
    }

    /// A session dropped without `stop()` ends its thread and frees itself.
    func testDroppedSessionEndsItsThread() throws {
        weak var weakSession: EmulatorSession?
        try autoreleasepool {
            let session = try makeSession()
            weakSession = session
            session.start()
            Thread.sleep(forTimeInterval: 0.2)
        }
        let deadline = Date(timeIntervalSinceNow: 3)
        while weakSession != nil && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(weakSession, "the emulation thread kept the session alive")
    }

    /// The same for a paused session, whose thread is waiting rather than running frames.
    func testDroppedPausedSessionEndsItsThread() throws {
        weak var weakSession: EmulatorSession?
        try autoreleasepool {
            let session = try makeSession()
            weakSession = session
            session.start()
            session.setPaused(true)
            Thread.sleep(forTimeInterval: 0.1)
        }
        let deadline = Date(timeIntervalSinceNow: 3)
        while weakSession != nil && Date() < deadline { RunLoop.current.run(until: Date(timeIntervalSinceNow: 0.05)) }
        XCTAssertNil(weakSession, "the paused emulation thread kept the session alive")
    }

    /// Frame memory is reused once nothing holds it, and never while a frame or an image does.
    func testFrameBuffersAreReusedOnlyWhenFree() throws {
        let session = try makeSession()
        let held = try XCTUnwrap(session.makeFrame())
        weak var imageBuffer: PixelBuffer?
        var image: CGImage?
        do {
            let next = try XCTUnwrap(session.makeFrame())
            XCTAssertFalse(held.buffer === next.buffer, "a held frame's memory was reused")
            imageBuffer = next.buffer
            image = next.cgImage
        }
        XCTAssertNotNil(image)
        let third = try XCTUnwrap(session.makeFrame())
        XCTAssertFalse(third.buffer === held.buffer || third.buffer === imageBuffer, "memory in use was reused")
        image = nil
        let fourth = try XCTUnwrap(session.makeFrame())
        XCTAssertTrue(fourth.buffer === imageBuffer, "memory freed by the image is reused")
        withExtendedLifetime((held, third)) {}
    }

    // MARK: State tags

    func testStatesAreTaggedWithCoreAndVersion() throws {
        let store = SaveStateStore(folder: folder)
        let sameBoy = EmulationCore.sameboy.stamp
        let mgba = EmulationCore.mgba.stamp

        try XCTUnwrap(sameBoy.sidecar).write(to: store.infoURL(1))
        XCTAssertEqual(store.stamp(in: 1), sameBoy)
        XCTAssertEqual(store.compatibility(of: 1, with: sameBoy), .compatible)
        XCTAssertEqual(store.compatibility(of: 1, with: mgba), .otherCore(sameBoy))
        let message = SaveStateStore.warning(for: .otherCore(sameBoy), running: mgba) ?? ""
        XCTAssertTrue(message.hasPrefix("This state was made with SameBoy; switch cores to load it"), message)

        // Older notes held only "core": "mGBA 0.10.5"; untagged states are mGBA's.
        try Data(#"{"core":"mGBA 0.10.4"}"#.utf8).write(to: store.infoURL(2))
        XCTAssertEqual(store.compatibility(of: 2, with: mgba), .otherVersion(CoreStamp(name: "mGBA", version: "0.10.4")))
        XCTAssertEqual(store.compatibility(of: 3, with: mgba), .compatible)
        XCTAssertEqual(store.compatibility(of: 3, with: sameBoy), .otherCore(mgba))
    }
}
