// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// A few ARM instructions, with `ldr rX, =value` literals collected into a pool after the code.
private struct ARMProgram {
    private var words: [UInt32] = []
    private var literals: [(index: Int, value: UInt32, rd: UInt32, cond: UInt32)] = []

    var here: Int { words.count }

    mutating func emit(_ word: UInt32) { words.append(word) }

    /// `ldr<cond> rd, =value`; cond 0xE is always, 0x0 is "if equal".
    mutating func ldr(_ rd: UInt32, _ value: UInt32, cond: UInt32 = 0xE) {
        literals.append((words.count, value, rd, cond))
        words.append(0)
    }

    /// `b<cond> target` (an instruction index).
    mutating func branch(to target: Int, cond: UInt32 = 0xE) {
        let offset = Int32(target - (words.count + 2))
        words.append(cond << 28 | 0x0A00_0000 | (UInt32(bitPattern: offset) & 0x00FF_FFFF))
    }

    var bytes: [UInt8] {
        var out = words
        for (n, literal) in literals.enumerated() {
            let slot = words.count + n
            out.append(literal.value)
            let offset = UInt32((slot - literal.index) * 4 - 8)
            out[literal.index] = literal.cond << 28 | 0x059F_0000 | literal.rd << 12 | offset
        }
        return out.flatMap { word in (0..<4).map { UInt8(truncatingIfNeeded: word >> (8 * $0)) } }
    }
}

/// The DS core (melonDS, interpreter only, its own free BIOS and generated firmware).
/// The test cartridge is generated here: a few dozen instructions of our own, no game.
final class DSCoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        emu_set_ds_options(folder.appendingPathComponent("firmware.bin").path, 0, false)
    }

    override func tearDownWithError() throws {
        emu_set_ds_options(nil, 0, false)
        try? FileManager.default.removeItem(at: folder)
    }

    /// The ARM7 copies the extra-keys register (which has the pen-down bit) to main RAM.
    /// The ARM9 shows the top screen from VRAM: blue, red while A is held, green while
    /// the pen is down.
    private func makeROM(name: String = "test.nds", rumble: Bool = false) throws -> URL {
        var arm9 = ARMProgram()
        arm9.emit(0xEE11_0F10)                 // mrc p15, 0, r0, c1, c0, 0
        arm9.emit(0xE3C0_0004)                 // bic r0, r0, #4: data cache off
        arm9.emit(0xEE01_0F10)                 // mcr p15, 0, r0, c1, c0, 0
        arm9.ldr(0, 0x0400_0304); arm9.ldr(1, 0x8003); arm9.emit(0xE580_1000)    // POWCNT1: LCDs, 2D engine A on top
        arm9.ldr(0, 0x0400_0240); arm9.emit(0xE3A0_1080); arm9.emit(0xE5C0_1000) // VRAMCNT_A: bank A to the LCD
        arm9.ldr(0, 0x0400_0000); arm9.ldr(1, 0x0002_0000); arm9.emit(0xE580_1000) // DISPCNT: show VRAM A
        let main = arm9.here
        if rumble {
            arm9.ldr(7, 0x0800_0000)
            arm9.emit(0xE288_8001)             // add r8, r8, #1
            arm9.emit(0xE1C7_80B0)             // strh r8, [r7]: a new value for the Rumble Pak's motor
        }
        arm9.ldr(3, 0x0400_0130); arm9.emit(0xE1D3_40B0)   // ldrh r4, KEYINPUT
        arm9.ldr(1, 0x7C00_7C00)                           // blue
        arm9.emit(0xE314_0001); arm9.ldr(1, 0x001F_001F, cond: 0) // A held: red
        arm9.ldr(5, 0x0220_0000); arm9.emit(0xE1D5_60B0)   // ldrh r6, the ARM7's copy
        arm9.emit(0xE316_0040); arm9.ldr(1, 0x03E0_03E0, cond: 0) // pen down: green
        arm9.ldr(0, 0x0680_0000); arm9.ldr(2, 256 * 192 / 2)
        let fill = arm9.here
        arm9.emit(0xE480_1004)                 // str r1, [r0], #4
        arm9.emit(0xE252_2001)                 // subs r2, r2, #1
        arm9.branch(to: fill, cond: 0x1)       // bne
        arm9.branch(to: main)

        var arm7 = ARMProgram()
        let loop = arm7.here
        arm7.ldr(0, 0x0400_0136); arm7.emit(0xE1D0_10B0)   // ldrh r1, EXTKEYIN
        arm7.ldr(2, 0x0220_0000); arm7.emit(0xE1C2_10B0)   // strh r1, [r2]
        arm7.branch(to: loop)

        let code9 = arm9.bytes, code7 = arm7.bytes
        var rom = [UInt8](repeating: 0, count: 0x1000)
        func put32(_ offset: Int, _ value: UInt32) {
            for i in 0..<4 { rom[offset + i] = UInt8(truncatingIfNeeded: value >> (8 * i)) }
        }
        let title = Array("PPTEST DS".utf8)
        rom.replaceSubrange(0..<title.count, with: title)
        rom.replaceSubrange(0x0C..<0x10, with: Array("####".utf8))   // homebrew
        put32(0x20, 0x200); put32(0x24, 0x0200_0000); put32(0x28, 0x0200_0000); put32(0x2C, UInt32(code9.count))
        put32(0x30, 0x800); put32(0x34, 0x0238_0000); put32(0x38, 0x0238_0000); put32(0x3C, UInt32(code7.count))
        put32(0x80, UInt32(rom.count))
        put32(0x84, 0x4000)
        rom.replaceSubrange(0x200..<(0x200 + code9.count), with: code9)
        rom.replaceSubrange(0x800..<(0x800 + code7.count), with: code7)
        var crc: UInt32 = 0xFFFF
        for byte in rom[0..<0x15E] {
            crc ^= UInt32(byte)
            for _ in 0..<8 { crc = crc & 1 != 0 ? (crc >> 1) ^ 0xA001 : crc >> 1 }
        }
        rom[0x15E] = UInt8(crc & 0xFF); rom[0x15F] = UInt8(crc >> 8)
        let url = folder.appendingPathComponent(name)
        try Data(rom).write(to: url)
        return url
    }

    private func create(rom: URL, save: URL) throws -> OpaquePointer {
        var message = [CChar](repeating: 0, count: 256)
        let emu = emu_create_with_core(EmulationCore.melonDS.kind, rom.path, save.path, nil, 48000, &message, message.count)
        return try XCTUnwrap(emu, String(cString: message))
    }

    /// Red, green and blue of the top screen's middle pixel, each 0 (off) or 0xFF (full).
    /// The DS's own full brightness comes out as 251, as on the hardware's 6-bit screen.
    private func topColour(_ emu: OpaquePointer) throws -> (UInt32, UInt32, UInt32) {
        let pixels = try XCTUnwrap(emu_framebuffer(emu))
        let p = pixels[96 * 256 + 128]
        func level(_ c: UInt32) -> UInt32 { c >= 0xF0 ? 0xFF : (c == 0 ? 0 : c) }
        return (level(p & 0xFF), level((p >> 8) & 0xFF), level((p >> 16) & 0xFF))
    }

    func testDetectsDSGames() throws {
        XCTAssertEqual(GamePlatform.detect(romURL: try makeROM()), .nds)
        XCTAssertEqual(GamePlatform(fileExtension: "NDS"), .nds)
        // A broken header checksum isn't a DS game, whatever the name.
        let rom = try makeROM(name: "broken.nds")
        var data = try Data(contentsOf: rom)
        data[0x15E] ^= 0xFF
        try data.write(to: rom)
        XCTAssertNotEqual(GamePlatform.detect(romURL: rom), .nds)
    }

    func testRunsShowsBothScreensAndTakesKeysAndTouch() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("game.sav"))
        defer { emu_destroy(emu) }
        XCTAssertEqual(emu_core_kind(emu), EmuCoreMelonDS)
        XCTAssertEqual(emu_platform(emu), EmuPlatformNDS)
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(emu, &width, &height)
        XCTAssertEqual(width, 256)
        XCTAssertEqual(height, 384, "both screens, top above bottom")
        XCTAssertEqual(emu_frames_per_second(emu), 59.83, accuracy: 0.05)
        var title = [CChar](repeating: 0, count: 32)
        emu_game_title(emu, &title, title.count)
        XCTAssertEqual(String(cString: title), "PPTEST DS")

        var audio = [Int16](repeating: 0, count: 8192)
        var frames = 0
        for _ in 0..<30 {
            emu_run_frame(emu)
            frames += emu_read_audio(emu, &audio, 4096)
        }
        XCTAssertEqual(Double(frames), 48000 / 2, accuracy: 1200, "half a second of 48 kHz sound")
        var (r, g, b) = try topColour(emu)
        XCTAssertEqual([r, g, b], [0, 0, 0xFF], "blue")

        emu_set_keys(emu, UInt32(EmuKeyA.rawValue))
        for _ in 0..<3 { emu_run_frame(emu) }
        (r, g, b) = try topColour(emu)
        XCTAssertEqual([r, g, b], [0xFF, 0, 0], "red while A is held")
        emu_set_keys(emu, 0)

        emu_touch(emu, 128, 96)
        for _ in 0..<3 { emu_run_frame(emu) }
        (r, g, b) = try topColour(emu)
        XCTAssertEqual([r, g, b], [0, 0xFF, 0], "green while the pen is down")
        emu_release_touch(emu)
        for _ in 0..<3 { emu_run_frame(emu) }
        (r, g, b) = try topColour(emu)
        XCTAssertEqual([r, g, b], [0, 0, 0xFF])
        XCTAssertTrue(emu_flush_save(emu))
    }

    func testStatesSaveAndLoad() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("s.sav"))
        defer { emu_destroy(emu) }
        emu_set_keys(emu, UInt32(EmuKeyA.rawValue))
        for _ in 0..<5 { emu_run_frame(emu) }
        let state = folder.appendingPathComponent("1.state")
        XCTAssertTrue(emu_save_state(emu, state.path))
        emu_set_keys(emu, 0)
        for _ in 0..<5 { emu_run_frame(emu) }
        XCTAssertEqual(try topColour(emu).0, 0)
        // Loading brings back the frame the game was on (red), until it draws again.
        XCTAssertTrue(emu_load_state(emu, state.path))
        XCTAssertFalse(emu_load_state(emu, folder.appendingPathComponent("missing.state").path))
        let junk = folder.appendingPathComponent("junk.state")
        try Data(repeating: 7, count: 1000).write(to: junk)
        XCTAssertFalse(emu_load_state(emu, junk.path))
        emu_run_frame(emu)
    }

    func testRumblePakBuzzesAndMicrophoneTakesSound() throws {
        // Rumble on: a Rumble Pak sits in the add-on slot and the game's writes buzz it.
        emu_set_ds_rumble_pak(true)
        let emu = try create(rom: try makeROM(rumble: true), save: folder.appendingPathComponent("r.sav"))
        let sensors = GameSensors(rawValue: emu_sensors(emu))
        XCTAssertTrue(sensors.contains(.rumble))
        XCTAssertTrue(sensors.contains(.mic))
        XCTAssertFalse(sensors.usesMotion)
        for _ in 0..<3 { emu_run_frame(emu) }
        XCTAssertEqual(emu_take_rumble(emu), 1)
        // Sound and blowing go in without trouble, more than the ring holds included.
        let tone = (0..<20_000).map { Int16(truncatingIfNeeded: ($0 % 100) * 300 - 15_000) }
        tone.withUnsafeBufferPointer { emu_feed_mic(emu, $0.baseAddress, $0.count) }
        emu_set_mic_blow(emu, true)
        for _ in 0..<3 { emu_run_frame(emu) }
        emu_set_mic_blow(emu, false)
        emu_run_frame(emu)
        emu_destroy(emu)

        // Rumble off: no Rumble Pak, so nothing buzzes.
        emu_set_ds_rumble_pak(false)
        defer { emu_set_ds_rumble_pak(true) }
        let plain = try create(rom: try makeROM(name: "p.nds", rumble: true), save: folder.appendingPathComponent("p.sav"))
        XCTAssertFalse(GameSensors(rawValue: emu_sensors(plain)).contains(.rumble))
        for _ in 0..<3 { emu_run_frame(plain) }
        XCTAssertEqual(emu_take_rumble(plain), 0)
        emu_destroy(plain)
    }

    func testOnlyOneDSGameAtATime() throws {
        let first = try create(rom: try makeROM(), save: folder.appendingPathComponent("a.sav"))
        var message = [CChar](repeating: 0, count: 256)
        let second = emu_create_with_core(EmulationCore.melonDS.kind, try makeROM(name: "b.nds").path,
                                          folder.appendingPathComponent("b.sav").path, nil, 48000, &message, message.count)
        XCTAssertNil(second)
        emu_destroy(first)
        let third = try create(rom: try makeROM(name: "c.nds"), save: folder.appendingPathComponent("c.sav"))
        emu_destroy(third)
    }

    private func makeSession(rom: URL, save: URL) throws -> EmulatorSession {
        let game = Game(id: UUID(), title: "DS", platform: .nds, romFileName: rom.lastPathComponent,
                        dateAdded: Date(), lastPlayed: nil)
        let session = try EmulatorSession(game: game, romURL: rom, saveURL: save, core: .melonDS)
        session.audio.isMuted = true
        return session
    }

    /// Delete the save while the game runs, close it (as the library's X does) while
    /// something still holds the session, and open a DS game again: it must start.
    func testDeletedSaveThenCloseFreesTheDSForTheNextGame() throws {
        let save = folder.appendingPathComponent("deleted.sav")
        try Data(repeating: 0xFF, count: 512).write(to: save)
        let held = try makeSession(rom: try makeROM(), save: save)   // e.g. a view on its way out
        held.start()
        Thread.sleep(forTimeInterval: 0.2)
        try FileManager.default.removeItem(at: save)
        held.setPaused(true)
        held.close()
        XCTAssertTrue(held.isClosed)
        let next = try makeSession(rom: try makeROM(name: "next.nds"), save: folder.appendingPathComponent("next.sav"))
        next.close()
        held.close()   // closing twice is harmless
        withExtendedLifetime(held) {}
    }

    /// A session nobody closed still can't block the next game: opening one closes it.
    func testAForgottenSessionIsClosedBeforeTheNextGame() throws {
        let forgotten = try makeSession(rom: try makeROM(), save: folder.appendingPathComponent("f1.sav"))
        forgotten.start()
        EmulatorSession.closeAll()
        XCTAssertTrue(forgotten.isClosed)
        let next = try makeSession(rom: try makeROM(name: "n.nds"), save: folder.appendingPathComponent("n.sav"))
        XCTAssertEqual(EmulatorSession.openCount, 1)
        next.close()
        XCTAssertEqual(EmulatorSession.openCount, 0)
        withExtendedLifetime(forgotten) {}
    }

    /// A save that can't be written still lets go of the DS: the save path is a folder.
    func testFailedSaveFlushStillReleasesTheDS() throws {
        let blocked = folder.appendingPathComponent("blocked.sav", isDirectory: true)
        try FileManager.default.createDirectory(at: blocked, withIntermediateDirectories: true)
        let emu = try create(rom: try makeROM(), save: blocked)
        emu_run_frame(emu)
        emu_destroy(emu)
        let next = try create(rom: try makeROM(name: "after.nds"), save: folder.appendingPathComponent("after.sav"))
        emu_destroy(next)
    }

    /// Save states asked of a closed game answer at once rather than never.
    func testStatesOnAClosedGameAnswerAtOnce() throws {
        let session = try makeSession(rom: try makeROM(), save: folder.appendingPathComponent("c.sav"))
        session.close()
        let answered = expectation(description: "answered")
        SaveStateStore(folder: folder).save(slot: 0, session: session) { ok in
            XCTAssertFalse(ok); answered.fulfill()
        }
        wait(for: [answered], timeout: 2)
    }

    /// The firmware is made once (no Nintendo files needed) and kept, with its own random
    /// address, the "Player" name, and the chosen online server as its DNS.
    func testFirmwareIsGeneratedKeptAndPointsAtTheServer() throws {
        let path = folder.appendingPathComponent("fw.bin").path
        let server = try XCTUnwrap(DSOnline.parse("167.235.229.36"))
        emu_set_ds_options(path, server, true)
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("f.sav"))
        emu_run_frame(emu)
        XCTAssertTrue(emu_flush_save(emu))
        emu_destroy(emu)
        let firmware = try Data(contentsOf: URL(fileURLWithPath: path))
        XCTAssertGreaterThanOrEqual(firmware.count, 0x20000)
        XCTAssertEqual(Array(firmware[0x36..<0x39]), [0x00, 0x09, 0xBF], "a DS-style address")
        // Connection 1 (256 bytes at length - 0x600): primary and secondary DNS at 0xC8 and 0xCC.
        let ap = firmware.count - 0x600
        XCTAssertEqual(Array(firmware[(ap + 0xC8)..<(ap + 0xD0)]), [167, 235, 229, 36, 167, 235, 229, 36])
        // The same address the next time.
        XCTAssertTrue(emu_ds_prepare_firmware(path))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[0x36..<0x3C], firmware[0x36..<0x3C])
        // Reset forgets the game's saved connection but keeps the address.
        XCTAssertTrue(emu_ds_reset_online_settings(path))
        XCTAssertEqual(try Data(contentsOf: URL(fileURLWithPath: path))[0x36..<0x3C], firmware[0x36..<0x3C])
    }

    func testServerAddressesAreChecked() {
        XCTAssertEqual(DSOnline.parse("167.235.229.36"), 0xA7EB_E524)
        XCTAssertEqual(DSOnline.parse(" 5.161.56.11 "), 0x05A1_380B)
        for bad in ["", "1.2.3", "1.2.3.4.5", "256.1.1.1", "a.b.c.d", "127.0.0.1", "0.1.2.3", "224.0.0.1", "01.2.3.4", "1..2.3"] {
            XCTAssertNil(DSOnline.parse(bad), bad)
        }
    }

    /// Online Multiplayer › DS: the popular list, the choice kept, bad addresses ignored, Reset.
    func testServerChoiceIsKeptAndReset() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "DSOnline-\(UUID())"))
        XCTAssertEqual(DSOnline.popular.map(\.name), ["Wiimmfi", "WiiLink WFC", "AltWFC"])
        XCTAssertEqual(DSOnline.popular.map(\.address), ["167.235.229.36", "5.161.56.11", "172.104.88.237"])
        XCTAssertEqual(DSOnline.serverAddress(defaults: defaults), "167.235.229.36", "Wiimmfi by default")
        DSOnline.setServerAddress("5.161.56.11", defaults: defaults)
        XCTAssertEqual(DSOnline.server(at: DSOnline.serverAddress(defaults: defaults))?.name, "WiiLink WFC")
        DSOnline.setServerAddress("192.168.1.20", defaults: defaults)
        XCTAssertEqual(DSOnline.serverAddress(defaults: defaults), "192.168.1.20")
        XCTAssertNil(DSOnline.server(at: "192.168.1.20"))
        defaults.set("not an address", forKey: DSOnline.serverKey)
        XCTAssertEqual(DSOnline.serverAddress(defaults: defaults), "167.235.229.36", "a bad stored value falls back")
        DSOnline.setServerAddress("172.104.88.237", defaults: defaults)
        DSOnline.reset(defaults: defaults)
        XCTAssertEqual(DSOnline.serverAddress(defaults: defaults), "167.235.229.36")
        for server in DSOnline.popular { XCTAssertNotNil(DSOnline.parse(server.address), server.name) }
    }

    func testDSUsesMelonDSAndItsControls() {
        XCTAssertEqual(EmulationCore.melonDS.platforms, [.nds])
        XCTAssertEqual(CoreSetting.core(for: .nds), .melonDS)
        XCTAssertTrue(GamePlatform.nds.hasFourFaceButtons)
        XCTAssertTrue(GamePlatform.nds.hasShoulders)
        XCTAssertTrue(GamePlatform.nds.hasTouchScreen)
        XCTAssertFalse(GamePlatform.snes.hasTouchScreen)
        XCTAssertEqual(GamePlatform.nds.screenAspect, 2.0 / 3.0, accuracy: 0.001)
    }
}

/// The DS skin: two stacked screens as large as fits, touches on the lower one.
final class DSLayoutTests: XCTestCase {
    let shapes = PadLayoutTests().shapes

    func testScreensAreLargeAndControlsStayOffThem() {
        for platform in [GamePlatform.nds, .n3ds] {
        for (shape, size, insets, full) in shapes {
            let name = "\(shape) \(platform)"
            let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: full)
            let threeDS = platform == .n3ds
            XCTAssertTrue(l.hasFaceDiamond && l.hasShoulders && l.hasTouchScreen, name)
            XCTAssertTrue(l.bounds.contains(l.screen.insetBy(dx: 0.5, dy: 0.5)), "\(name): screen off the display")
            var named: [(String, CGRect)] = [("dpad", l.dpad), ("a", l.a), ("b", l.b), ("x", l.x), ("y", l.y),
                                             ("l", l.l), ("r", l.r), ("select", l.select), ("start", l.start), ("menu", l.menu)]
            if full && size.height / size.width < 0.6 {
                // Full screen on a wide phone: the two screens side by side (FullScreenFillTests).
                XCTAssertEqual(l.screenParts.count, 2, name)
                named.append(("home", l.home))
            } else if full {
                // Full screen on the foldable: the picture whole, both screens stacked, see-through keys over it.
                XCTAssertEqual(l.screen.width / l.screen.height, threeDS ? 5.0 / 6.0 : 2.0 / 3.0, accuracy: 0.01, name)
                XCTAssertTrue(l.screenParts.isEmpty, name)
                let snes = SkinLayout(size: size, insets: insets, platform: .snes, fullScreen: full)
                XCTAssertGreaterThanOrEqual(l.screen.height, snes.screen.height - 0.01, name)
                named.append(("home", l.home))
            } else {
                // Skinned: two screens apart, stacked upright and side by side on its side.
                // The touch screen is 4:3; the top one 4:3 on the DS and 5:3 on the 3DS.
                XCTAssertNotEqual(l.dsLook, .none, name)
                XCTAssertEqual(l.upperScreen.width / l.upperScreen.height, threeDS ? 5.0 / 3.0 : 4.0 / 3.0, accuracy: 0.01, name)
                XCTAssertEqual(l.lowerScreen.width / l.lowerScreen.height, 4.0 / 3.0, accuracy: 0.01, name)
                for screen in [l.upperScreen, l.lowerScreen] {
                    XCTAssertTrue(l.bounds.contains(screen), "\(name): a screen off the display")
                }
                if size.width > size.height {
                    XCTAssertGreaterThan(l.lowerScreen.minX, l.upperScreen.maxX, "\(name): side by side")
                    XCTAssertEqual(l.lowerScreen.minY, l.upperScreen.minY, accuracy: 0.5, name)
                    XCTAssertEqual(l.lowerScreen.height, l.upperScreen.height, accuracy: 0.5, name)
                    XCTAssertGreaterThanOrEqual(l.upperScreen.height, size.height * 0.4, "\(name): screens large")
                } else {
                    XCTAssertGreaterThan(l.lowerScreen.minY, l.upperScreen.maxY, "\(name): top screen above")
                    // Centred under the top screen, unless the folded foldable's camera narrowed it.
                    if SkinLayout.coverCamera(size: size, insets: insets) == nil || threeDS {
                        XCTAssertEqual(l.lowerScreen.midX, l.upperScreen.midX, accuracy: 0.5, name)
                    }
                    XCTAssertGreaterThanOrEqual(l.upperScreen.width, size.width * 0.5, "\(name): screens large")
                }
                // Home on the skin too, near Menu.
                XCTAssertFalse(l.home.isEmpty, "\(name): a Home key")
                named.append(("home", l.home))
                XCTAssertEqual(l.touchScreen, l.lowerScreen, name)
                XCTAssertEqual(l.screen, l.upperScreen.union(l.lowerScreen), name)
                named += l.keyLabels.map { ($0.text, $0.frame) }
                if threeDS { named.append(("circle pad", l.circlePad)) }
            }
            for (i, (first, a)) in named.enumerated() {
                XCTAssertFalse(a.isEmpty, "\(name): no \(first)")
                XCTAssertTrue(l.bounds.contains(a), "\(name): \(first) off the display")
                XCTAssertLessThanOrEqual(a.maxY, size.height - insets.bottom + 0.5, "\(name): \(first) on the home indicator")
                for (second, b) in named[(i + 1)...] where !(Set(["a", "b", "x", "y"]).isSuperset(of: [first, second])) {
                    // A key's name printed on the key itself is fine.
                    if first.uppercased() == second.uppercased() && (a.contains(b) || b.contains(a)) { continue }
                    XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                }
                // Off both screens unless in full screen, so touches there reach the game.
                if !full {
                    XCTAssertFalse(a.intersects(l.upperScreen) || a.intersects(l.lowerScreen), "\(name): \(first) over a screen")
                }
            }
        }
        }
    }

    /// Open foldable or tablet: the clamshell. Phones and the folded foldable: the compact pad.
    func testClamshellWhereThereIsRoomCompactElsewhere() {
        for (name, size, insets, full) in shapes where !full {
            let l = SkinLayout(size: size, insets: insets, platform: .nds)
            let roomy = min(size.width, size.height) / max(size.width, size.height) > 0.6
            XCTAssertEqual(l.dsLook, roomy ? .clamshell : .compact, name)
            XCTAssertEqual(l.l.minY, l.r.minY, accuracy: 0.5, "\(name): L and R level")
            XCTAssertEqual(l.l.width, l.r.width, accuracy: 0.5, name)
            if l.dsLook == .compact {
                // L and R hang from the screens' lower edge; Menu, Start, Select in a row.
                XCTAssertEqual(l.l.minY, l.lowerScreen.maxY, accuracy: 0.5, name)
                if size.width < size.height {
                    XCTAssertTrue(l.panel.contains(l.l) && l.panel.contains(l.r), "\(name): L and R in the panel")
                    XCTAssertEqual(l.l.maxY, l.panel.maxY, accuracy: 0.5, "\(name): down to the panel's edge")
                    XCTAssertEqual(l.l.minX, l.upperScreen.minX, accuracy: 2, "\(name): L under the screens' corner")
                    XCTAssertEqual(l.r.maxX, l.upperScreen.maxX, accuracy: 2, name)
                } else {
                    XCTAssertEqual(l.l.maxX, l.upperScreen.maxX, accuracy: 0.5, "\(name): L under the top screen's inner corner")
                    XCTAssertEqual(l.r.minX, l.lowerScreen.minX, accuracy: 0.5, name)
                }
                XCTAssertTrue(l.panel.contains(l.upperScreen) && l.panel.contains(l.lowerScreen), name)
                let upright = size.width < size.height
                let rowNames = l.keyLabels.filter { $0.text != "HOME" }
                XCTAssertEqual(rowNames.map(\.text), upright ? ["MENU", "SELECT", "START"] : ["MENU", "START", "SELECT"], name)
                XCTAssertEqual(l.keyLabels.filter { $0.text == "HOME" }.count, 1, "\(name): Home named")
                let rowKeys = upright ? [l.menu, l.select, l.start] : [l.menu, l.start, l.select]
                for (label, key) in zip(rowNames, rowKeys) {
                    if upright {
                        // Equal pills with their names on them.
                        XCTAssertTrue(key.insetBy(dx: -0.5, dy: -0.5).contains(label.frame), "\(name): \(label.text) on its key")
                        XCTAssertEqual(key.size.width, l.menu.width, accuracy: 0.5, "\(name): equal keys")
                        XCTAssertGreaterThan(key.width, key.height, "\(name): a pill")
                    } else {
                        XCTAssertEqual(label.frame.midY, key.midY, accuracy: 0.5, "\(name): \(label.text) beside its key")
                        XCTAssertTrue(label.frame.minX >= key.maxX || label.frame.maxX <= key.minX, name)
                    }
                }
                XCTAssertEqual(l.menu.midY, l.start.midY, accuracy: 0.5, name)
                XCTAssertEqual(l.start.midY, l.select.midY, accuracy: 0.5, name)
                if upright {
                    // Grouped in the middle: Menu, Home | Select, Start, mirrored.
                    XCTAssertTrue(l.menu.midX < l.home.midX && l.home.midX < l.select.midX && l.select.midX < l.start.midX,
                                  "\(name): Menu, Home, Select, Start")
                    XCTAssertEqual((l.menu.midX + l.start.midX) / 2, size.width / 2, accuracy: 0.5, "\(name): centred")
                    XCTAssertEqual((l.home.midX + l.select.midX) / 2, size.width / 2, accuracy: 0.5, "\(name): mirrored")
                    XCTAssertLessThan(l.start.maxX - l.menu.minX, size.width * 0.7, "\(name): grouped, not edge to edge")
                } else {
                    XCTAssertTrue(l.menu.midX < l.start.midX && l.start.midX < l.select.midX, "\(name): Menu, Start, Select")
                }
                if size.width < size.height {
                    XCTAssertGreaterThan(l.menu.minY, max(l.dpad.maxY, l.b.maxY) - 1, "\(name): the row along the bottom")
                } else {
                    XCTAssertTrue(l.menu.minX > l.dpad.maxX && rowNames[2].frame.maxX < l.y.minX, "\(name): the row between the d-pad and keys")
                    XCTAssertEqual((l.menu.minX + rowNames[2].frame.maxX) / 2, size.width / 2, accuracy: 8,
                                   "\(name): the row centred")
                }
            } else if size.width < size.height {
                // Lid, hinge, lower half; the touch screen between L/d-pad and R/keys.
                XCTAssertTrue(l.lid.contains(l.upperBezel), name)
                XCTAssertTrue(l.base.contains(l.lowerBezel), name)
                XCTAssertGreaterThanOrEqual(l.hinge.minY, l.lid.maxY, name)
                XCTAssertGreaterThanOrEqual(l.base.minY, l.hinge.maxY, name)
                XCTAssertEqual(l.speakers.count, 2, name)
                XCTAssertLessThan(l.dpad.maxX, l.lowerBezel.minX, name)
                XCTAssertGreaterThan(l.a.minX, l.lowerBezel.maxX, name)
                XCTAssertLessThan(l.l.maxY, l.dpad.minY, "\(name): L above the d-pad")
                XCTAssertTrue(l.hinge.contains(l.wordmark), "\(name): the wordmark on the hinge")
            } else {
                // On its side: L/R under the screens, the d-pad and keys below them.
                XCTAssertGreaterThan(l.l.minY, l.panel.maxY, name)
                XCTAssertLessThan(l.l.maxY, l.dpad.minY, name)
                XCTAssertLessThan(l.wordmark.maxY, l.panel.minY, "\(name): wordmark top centre")
                XCTAssertEqual(l.wordmark.midX, size.width / 2, accuracy: 0.5, name)
            }
        }
    }

    /// The full-screen setting is for landscape: upright, the DS and 3DS keep their skins.
    func testFullScreenSettingLeavesUprightSkinned() {
        for platform in [GamePlatform.nds, .n3ds] {
            for (size, insets) in [(CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
                                   (CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
                                   (CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0))] {
                let l = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: true)
                XCTAssertNotEqual(l.dsLook, .none, "\(platform) at \(size)")
                let skinned = SkinLayout(size: size, insets: insets, platform: platform)
                XCTAssertEqual(l.upperScreen, skinned.upperScreen, "\(platform) at \(size)")
                XCTAssertEqual(l.dpad, skinned.dpad, "\(platform) at \(size)")
                XCTAssertEqual(l.home, skinned.home, "\(platform) at \(size)")
            }
        }
    }

    func testTouchScreenIsTheLowerScreenAndMapsToItsPixels() {
        let l = SkinLayout(size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                           platform: .nds)
        let t = l.touchScreen
        XCTAssertEqual(t, l.lowerScreen)
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.minX, y: t.minY))! == (0, 0))
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.maxX - 0.01, y: t.maxY - 0.01))! == (255, 191))
        let middle = l.touchScreenPixel(at: CGPoint(x: t.midX, y: t.midY))!
        XCTAssertTrue((127...128).contains(middle.x) && (95...96).contains(middle.y))
        XCTAssertNil(l.touchScreenPixel(at: CGPoint(x: t.midX, y: t.minY - 1)), "the gap isn't touch-sensitive")
        XCTAssertNil(l.touchScreenPixel(at: CGPoint(x: l.upperScreen.midX, y: l.upperScreen.midY)), "nor the top screen")
        let snes = SkinLayout(size: CGSize(width: 466, height: 678), insets: .zero, platform: .snes)
        XCTAssertTrue(snes.touchScreen.isEmpty)
        XCTAssertNil(snes.touchScreenPixel(at: CGPoint(x: snes.screen.midX, y: snes.screen.midY)))
    }

    /// The picture's top half goes to the top screen, its bottom half to the touch screen,
    /// placed relative to the screen view (which covers both).
    func testScreenPartsSplitThePicture() {
        for (name, size, insets, full) in shapes {
            let l = SkinLayout(size: size, insets: insets, platform: .nds, fullScreen: full)
            guard !full else { continue }
            let parts = l.screenParts
            XCTAssertEqual(parts.count, 2, name)
            XCTAssertEqual(parts[0].source, CGRect(x: 0, y: 0, width: 1, height: 0.5), name)
            XCTAssertEqual(parts[1].source, CGRect(x: 0, y: 0.5, width: 1, height: 0.5), name)
            XCTAssertEqual(parts[0].frame, l.upperScreen.offsetBy(dx: -l.screen.minX, dy: -l.screen.minY), name)
            XCTAssertEqual(parts[1].frame, l.lowerScreen.offsetBy(dx: -l.screen.minX, dy: -l.screen.minY), name)
        }
        XCTAssertTrue(SkinLayout(size: CGSize(width: 402, height: 874), insets: .zero, platform: .snes).screenParts.isEmpty)
        // The 3DS: the whole top screen, and the 320-pixel-wide touch screen centred under it.
        let threeDS = SkinLayout(size: CGSize(width: 402, height: 874), insets: .zero, platform: .n3ds).screenParts
        XCTAssertEqual(threeDS.map(\.source), [CGRect(x: 0, y: 0, width: 1, height: 0.5), CGRect(x: 0.1, y: 0.5, width: 0.8, height: 0.5)])
        // Sideways full screen on a phone: the two screens side by side.
        XCTAssertEqual(SkinLayout(size: CGSize(width: 874, height: 402), insets: .zero, platform: .n3ds, fullScreen: true).screenParts.count, 2)
    }

    /// Every iPhone shape, upright and on its side: the compact pad, both screens clear of the
    /// notch or island, nothing over them, everything above the home indicator.
    func testCompactPadOnEveryPhone() {
        for phone in PhoneLayoutTests.phones {
            let landscape = CGSize(width: phone.size.height, height: phone.size.width)
            for (orientation, size, insets) in [("portrait", phone.size, phone.portrait), ("landscape", landscape, phone.landscape)] {
            for platform in [GamePlatform.nds, .n3ds] {
                let name = "\(phone.name) \(orientation) \(platform)"
                let l = SkinLayout(size: size, insets: insets, platform: platform)
                XCTAssertEqual(l.dsLook, .compact, name)
                let safe = CGRect(x: insets.left, y: insets.top, width: size.width - insets.left - insets.right,
                                  height: size.height - insets.top - insets.bottom)
                XCTAssertEqual(l.lowerScreen.width / l.lowerScreen.height, 4.0 / 3.0, accuracy: 0.01, name)
                for screen in [l.upperScreen, l.lowerScreen] {
                    XCTAssertTrue(safe.contains(screen), "\(name): a screen outside the safe area")
                }
                XCTAssertTrue(l.bounds.contains(l.panel), name)
                var controls = [l.dpad, l.a, l.b, l.x, l.y, l.l, l.r, l.menu, l.start, l.select]
                if platform == .n3ds {
                    XCTAssertFalse(l.circlePad.isEmpty, name)
                    XCTAssertGreaterThanOrEqual(l.circlePad.width, 70, "\(name): circle pad big enough for a thumb")
                    for other in controls { XCTAssertFalse(l.circlePad.intersects(other), "\(name): circle pad overlaps") }
                    controls.append(l.circlePad)
                }
                for control in controls {
                    XCTAssertTrue(safe.contains(control), "\(name): \(control) outside the safe area")
                    XCTAssertFalse(control.intersects(l.upperScreen) || control.intersects(l.lowerScreen), "\(name): over a screen")
                }
                // The keys' names stay in the safe area, clear of everything else.
                for label in l.keyLabels {
                    XCTAssertTrue(safe.contains(label.frame), "\(name): \(label.text) outside the safe area")
                    // A name printed on its own key is fine.
                    for control in controls + [l.upperScreen, l.lowerScreen] where !control.contains(label.frame) {
                        XCTAssertFalse(label.frame.intersects(control), "\(name): \(label.text) overlaps a control")
                    }
                }
            }
            }
        }
    }

    /// The foldable, open and folded, upright and on its side: the clamshell where the
    /// reference screenshots put things, as fractions of the display, within a few points.
    /// Only the folded foldable's camera moves anything: the top screen narrows away from it.
    func testDuoClamshellMatchesTheReferenceGeometry() {
        struct Case { let name: String; let size: CGSize; let insets: UIEdgeInsets; let image: CGSize
            let dpad: CGPoint; let face: CGPoint; let l: CGPoint; let r: CGPoint
            let start: CGPoint; let select: CGPoint; let menu: CGPoint; let lower: CGPoint; let upper: CGPoint? }
        let cases = [
            Case(name: "open upright", size: CGSize(width: 669, height: 951), insets: UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0),
                 image: CGSize(width: 1615, height: 2296), dpad: CGPoint(x: 185, y: 1671), face: CGPoint(x: 1429, y: 1680),
                 l: CGPoint(x: 185.5, y: 1431), r: CGPoint(x: 1429.5, y: 1431), start: CGPoint(x: 1409, y: 1970),
                 select: CGPoint(x: 1409, y: 2083), menu: CGPoint(x: 124, y: 2083), lower: CGPoint(x: 807.5, y: 1706.5),
                 upper: CGPoint(x: 807.5, y: 556)),
            Case(name: "open on its side", size: CGSize(width: 951, height: 669), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                 image: CGSize(width: 2296, height: 1615), dpad: CGPoint(x: 263, y: 1329), face: CGPoint(x: 2017, y: 1340),
                 l: CGPoint(x: 263, y: 1056.5), r: CGPoint(x: 2017, y: 1056.5), start: CGPoint(x: 1626, y: 1264),
                 select: CGPoint(x: 1626, y: 1383), menu: CGPoint(x: 542, y: 1383), lower: CGPoint(x: 1711, y: 576.5),
                 upper: CGPoint(x: 586, y: 576.5)),
            Case(name: "folded upright", size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                 image: CGSize(width: 1398, height: 2034), dpad: CGPoint(x: 161, y: 1471), face: CGPoint(x: 1237, y: 1479),
                 l: CGPoint(x: 161.5, y: 1262), r: CGPoint(x: 1236.5, y: 1262), start: CGPoint(x: 1220, y: 1730),
                 select: CGPoint(x: 1220, y: 1828), menu: CGPoint(x: 108, y: 1828), lower: CGPoint(x: 699.5, y: 1501.5),
                 upper: nil),
        ]
        for c in cases {
            let sx = c.size.width / c.image.width, sy = c.size.height / c.image.height
            func at(_ p: CGPoint) -> CGPoint { CGPoint(x: p.x * sx, y: p.y * sy) }
            func near(_ rect: CGRect, _ p: CGPoint, _ what: String, _ tolerance: CGFloat = 3) {
                XCTAssertEqual(rect.midX, at(p).x, accuracy: tolerance, "\(c.name): \(what) across")
                XCTAssertEqual(rect.midY, at(p).y, accuracy: tolerance, "\(c.name): \(what) down")
            }
            let l = SkinLayout(size: c.size, insets: c.insets, platform: .nds)
            XCTAssertEqual(l.dsLook, .clamshell, c.name)
            near(l.dpad, c.dpad, "d-pad")
            near([l.a, l.b, l.x, l.y].reduce(CGRect.null) { $0.union($1) }, c.face, "keys")
            near(l.l, c.l, "L"); near(l.r, c.r, "R")
            near(l.lowerScreen, c.lower, "touch screen")
            if let upper = c.upper { near(l.upperScreen, upper, "top screen") }
            XCTAssertFalse(l.home.isEmpty, "\(c.name): a Home key")
            if c.size.width > c.size.height {
                // On its side the keys keep the reference's places, named to the right.
                near(l.start, c.start, "Start"); near(l.select, c.select, "Select"); near(l.menu, c.menu, "Menu")
                let rowNames = l.keyLabels.filter { $0.text != "HOME" }
                XCTAssertEqual(rowNames.map(\.text), ["MENU", "START", "SELECT"], c.name)
                for (label, key) in zip(rowNames, [l.menu, l.start, l.select]) {
                    XCTAssertGreaterThan(label.frame.minX, key.maxX, "\(c.name): \(label.text) to the right of its key")
                    XCTAssertEqual(label.frame.midY, key.midY, accuracy: 0.5, c.name)
                }
            } else {
                // Upright they share one row under the touch screen, each named under it.
                XCTAssertEqual(l.keyLabels.map(\.text), ["MENU", "HOME", "SELECT", "START"], c.name)
            }
            // The 3DS: the same places, its circle pad where the DS has the d-pad.
            let n3ds = SkinLayout(size: c.size, insets: c.insets, platform: .n3ds)
            XCTAssertEqual(n3ds.dsLook, .clamshell, c.name)
            XCTAssertEqual(n3ds.upperScreen.width / n3ds.upperScreen.height, 5.0 / 3.0, accuracy: 0.01, c.name)
            if c.size.width < c.size.height {
                near(n3ds.lowerScreen, c.lower, "3DS touch screen")
            } else {
                // Side by side the wide top screen takes more of the row; both stay level.
                XCTAssertEqual(n3ds.lowerScreen.midY, at(c.lower).y, accuracy: 3, "\(c.name): 3DS touch screen down")
            }
            near(n3ds.r, c.r, "3DS R")
            XCTAssertGreaterThanOrEqual(n3ds.circlePad.width, 70, "\(c.name): circle pad big enough for a thumb")
        }
        // Folded upright, the top screen is centred and as large as the display allows,
        // running under the camera, with the touch screen centred below it.
        let foldedSize = CGSize(width: 466, height: 678), foldedInsets = UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)
        for platform in [GamePlatform.nds, .n3ds] {
            let folded = SkinLayout(size: foldedSize, insets: foldedInsets, platform: platform)
            XCTAssertEqual(folded.upperScreen.midX, foldedSize.width / 2, accuracy: 0.5, "\(platform): top screen centred")
            XCTAssertEqual(folded.lowerScreen.midX, foldedSize.width / 2, accuracy: 0.5, "\(platform): touch screen centred")
            XCTAssertGreaterThanOrEqual(folded.upperScreen.width, 1198.0 / 3, "\(platform): top screen at least the reference's size")
        }
        // Folded on its side, either way round, the screens stay large and the controls in place.
        for insets in [UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)] {
            let size = CGSize(width: 678, height: 466)
            let side = SkinLayout(size: size, insets: insets, platform: .nds)
            XCTAssertEqual(side.dsLook, .clamshell)
            XCTAssertGreaterThanOrEqual(side.upperScreen.height, 675.0 / 3 * 0.85, "screens large")
            XCTAssertEqual(side.dpad.midX, 228.0 / 3, accuracy: 4, "d-pad where the reference has it")
            XCTAssertEqual(side.l.midY, 910.0 / 3, accuracy: 3, "L where the reference has it")
        }
    }

    /// In every clamshell layout the controls keep a small gap from the touch screen's bezel,
    /// the shell reaches every edge of the display, and the key labels line up.
    func testClamshellGapsEdgesAndLabels() {
        let layouts: [(CGSize, UIEdgeInsets)] = [
            (CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
            (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)),
            (CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
            (CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
            (CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20)),
        ]
        for (size, insets) in layouts {
            for platform in [GamePlatform.nds, .n3ds] {
                let l = SkinLayout(size: size, insets: insets, platform: platform)
                guard l.dsLook == .clamshell else { XCTFail("\(platform) \(size) not a clamshell"); continue }
                let name = "\(platform) \(size)"
                for control in l.controlsBesideScreens {
                    XCTAssertGreaterThanOrEqual(SkinLayout.gap(control, l.lowerBezel), 4, "\(name): gap to the touch screen")
                }
                for label in l.keyLabels {
                    XCTAssertGreaterThanOrEqual(label.frame.minX, 0, "\(name): \(label.text) on screen")
                    XCTAssertLessThanOrEqual(label.frame.maxX, size.width, "\(name): \(label.text) on screen")
                }
                let byText = Dictionary(uniqueKeysWithValues: l.keyLabels.map { ($0.text, $0.frame) })
                // (Upright, all four keys share one row under the touch screen: SkinLayoutTests.)
                if size.width > size.height, let start = byText["START"], let select = byText["SELECT"] {
                    XCTAssertEqual(start.minX, select.minX, accuracy: 0.5, "\(name): START and SELECT in a column")
                    XCTAssertEqual(start.midY, l.start.midY, accuracy: 0.5, "\(name): START centred on its key")
                    XCTAssertEqual(select.midY, l.select.midY, accuracy: 0.5, "\(name): SELECT centred on its key")
                }
                if size.width < size.height {
                    XCTAssertEqual(l.lid.minX, 0, "\(name): lid to the left edge")
                    XCTAssertEqual(l.lid.maxX, size.width, "\(name): lid to the right edge")
                    XCTAssertEqual(l.lid.minY, 0, "\(name): lid to the top")
                    XCTAssertEqual(l.base.maxY, size.height, accuracy: 0.5, "\(name): base to the bottom")
                }
            }
        }
    }

    /// On a 393 x 852 pt iPhone the pad follows the reference proportions: the same control
    /// sizes and places, the screens as large as the Dynamic Island and home indicator allow
    /// (the reference runs its top screen under the island and its keys into the side strips).
    func testCompactPadMatchesTheReferenceGeometry() {
        func near(_ value: CGFloat, _ target: CGFloat, _ tolerance: CGFloat, _ what: String) {
            XCTAssertEqual(value, target, accuracy: tolerance, what)
        }
        let p = SkinLayout(size: CGSize(width: 393, height: 852), insets: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
                           platform: .nds)
        near(p.dpad.width, 156.7, 1, "d-pad size")
        near(p.dpad.midX, 95.7, 1, "d-pad across")
        near(p.dpad.midY, 696.7, 4, "d-pad down")
        for (key, x, y, name) in [(p.x, 294.7, 643.3, "X"), (p.y, 240.7, 696.7, "Y"), (p.a, 348.0, 696.7, "A"), (p.b, 294.7, 750.0, "B")] {
            near(key.width, 55, 1, "\(name) size")
            near(key.midX, x, 1, "\(name) across")
            near(key.midY, y, 4, "\(name) down")
        }
        // Menu, Home, Select and Start grouped in the middle of the bottom row.
        XCTAssertTrue(p.menu.midX < p.home.midX && p.home.midX < p.select.midX && p.select.midX < p.start.midX,
                      "Menu, Home, Select, Start")
        near(p.home.midY, p.menu.midY, 0.5, "Home in the row")
        near((p.menu.midX + p.start.midX) / 2, 393 / 2, 0.5, "the group centred")
        near(p.menu.midY, 811.7, 4, "the row")
        near(p.menu.height, 18, 0.5, "the row's keys")
        near(p.panel.minX, 8.3, 0.5, "panel left")
        near(p.panel.maxX, 385, 0.5, "panel right")
        near(p.panel.maxY, 594, 4, "panel bottom")
        near(p.l.height, 32.3, 0.5, "L")
        near(p.l.maxY, 594, 4, "L")
        near(p.lowerScreen.maxY, 562.7, 4, "touch screen bottom")
        near(p.lowerScreen.minY - p.upperScreen.maxY, 12, 0.5, "between the screens")
        near(p.upperScreen.midX, 196.5, 0.5, "screens centred")
        XCTAssertEqual(p.upperScreen.minY, 59, accuracy: 2, "top screen right under the island")
        XCTAssertGreaterThanOrEqual(p.upperScreen.width, 320, "338.7 in the reference")

        let q = SkinLayout(size: CGSize(width: 852, height: 393), insets: UIEdgeInsets(top: 0, left: 59, bottom: 21, right: 59),
                           platform: .nds)
        // Just below the top, so the screens' frames are drawn whole.
        near(q.upperScreen.minY, 7, 0.5, "screens from the top")
        near(q.lowerScreen.minX - q.upperScreen.maxX, 14, 0.5, "between the screens (narrower than the reference's 26.7, so the screens get the room)")
        near((q.upperScreen.minX + q.lowerScreen.maxX) / 2, 426, 0.5, "screens centred")
        XCTAssertGreaterThanOrEqual(q.upperScreen.height, 235, "245 in the reference")
        near(q.l.maxX, q.upperScreen.maxX, 0.5, "L under the top screen's inner corner")
        near(q.l.width, 150, 0.5, "L")
        near(q.l.height, 37.7, 0.5, "L")
        near(q.dpad.width, 122, 1, "d-pad size (the keys' diamond's height)")
        near(q.a.width, 44, 1, "key size (a little under the reference's 48)")
        near(q.a.midX - q.y.midX, 78, 1, "key spread")
        near(q.menu.midY, q.b.midY, 0.5, "the row level with B")
        near(q.start.midX, 401.7, 6, "Start")
        near(q.dpad.midY, q.y.midY, 0.5, "d-pad level with the keys")
        XCTAssertGreaterThanOrEqual(q.dpad.minX, 59, "clear of the island's side")
        XCTAssertLessThanOrEqual(q.a.maxX, 852 - 59, "clear of the other side")
    }

    /// Every DS and 3DS skin with a shell shows both the power and the charge light, named,
    /// on the display and clear of the screens, the controls and their names.
    func testEveryDSLayoutHasPowerAndChargeLights() {
        let shapes: [(String, CGSize, UIEdgeInsets)] = [
            ("closed portrait", CGSize(width: 466, height: 678), UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84)),
            ("closed landscape", CGSize(width: 678, height: 466), UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0)),
            ("open portrait", CGSize(width: 669, height: 951), UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0)),
            ("open landscape", CGSize(width: 951, height: 669), UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20)),
            ("iPhone portrait", CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
            ("iPhone landscape", CGSize(width: 874, height: 402), UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
            ("small iPhone portrait", CGSize(width: 375, height: 667), UIEdgeInsets(top: 20, left: 0, bottom: 0, right: 0)),
            ("small iPhone landscape", CGSize(width: 667, height: 375), UIEdgeInsets(top: 0, left: 0, bottom: 0, right: 0)),
            ("Max portrait", CGSize(width: 440, height: 956), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
            ("Max landscape", CGSize(width: 956, height: 440), UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        ]
        for (name, size, insets) in shapes {
            for platform in [GamePlatform.nds, .n3ds] {
                let l = SkinLayout(size: size, insets: insets, platform: platform)
                let what = "\(name) \(platform)"
                XCTAssertFalse(l.powerLight.isEmpty, "\(what): a power light")
                XCTAssertFalse(l.chargeLight.isEmpty, "\(what): a charge light")
                XCTAssertEqual(Set(l.lightLabels.map(\.text)), ["POWER", "CHARGE"], what)
                let parts = [l.powerLight, l.chargeLight] + l.lightLabels.map(\.frame)
                XCTAssertFalse(l.powerLight.intersects(l.chargeLight), what)
                let taken = ([l.upperScreen, l.lowerScreen, l.dpad, l.circlePad, l.a, l.b, l.x, l.y, l.l, l.r,
                              l.menu, l.home, l.start, l.select, l.wordmark] + l.keyLabels.map(\.frame)).filter { !$0.isEmpty }
                for part in parts {
                    XCTAssertTrue(l.bounds.contains(part), "\(what): a light off the display")
                    XCTAssertFalse(taken.contains { $0.intersects(part) }, "\(what): a light over the screens or a control")
                }
            }
        }
    }

    /// The charge light follows the battery; the power light goes red when it's low.
    func testBatteryDrivesTheLights() {
        XCTAssertEqual(BatteryStatus.from(state: .charging, level: 0.1), BatteryStatus(charge: .charging, isLow: false))
        XCTAssertEqual(BatteryStatus.from(state: .full, level: 1), BatteryStatus(charge: .full, isLow: false))
        XCTAssertEqual(BatteryStatus.from(state: .unplugged, level: 0.15), BatteryStatus(charge: .unplugged, isLow: true))
        XCTAssertEqual(BatteryStatus.from(state: .unplugged, level: 0.5), BatteryStatus(charge: .unplugged, isLow: false))
        XCTAssertEqual(BatteryStatus.from(state: .unknown, level: -1), BatteryStatus(charge: .unplugged, isLow: false))
        XCTAssertNotNil(BatteryStatus(charge: .charging, isLow: false).chargeColor)
        XCTAssertNotNil(BatteryStatus(charge: .full, isLow: false).chargeColor)
        XCTAssertNil(BatteryStatus(charge: .unplugged, isLow: false).chargeColor)
    }
}

extension DSCoreTests {
    func testStatesInMemoryAndActionReplayCodes() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("m.sav"))
        defer { emu_destroy(emu) }
        for _ in 0..<5 { emu_run_frame(emu) }
        var size = 0
        let raw = try XCTUnwrap(emu_save_state_to_memory(emu, &size))
        let state = Data(bytesNoCopy: raw, count: size, deallocator: .free)
        print("[rewind] DS state: \(size / 1024) KB raw")
        for _ in 0..<5 { emu_run_frame(emu) }
        XCTAssertTrue(state.withUnsafeBytes { emu_load_state_from_memory(emu, $0.bindMemory(to: UInt8.self).baseAddress, size) })
        emu_run_frame(emu)

        let codes = ["02000000 00000001", "12345678", "02000004 00000002\n02000008 00000003", "oops"]
        var accepted = [Bool](repeating: false, count: codes.count)
        var pointers = codes.map { UnsafePointer<CChar>(strdup($0)) }
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        pointers.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
                emu_set_cheats(emu, $0, codes.count, &accepted)
            }
        }
        XCTAssertEqual(accepted, [true, false, true, false])
        for _ in 0..<3 { emu_run_frame(emu) }
    }
}
