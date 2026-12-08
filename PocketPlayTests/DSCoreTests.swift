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
    private func makeROM(name: String = "test.nds") throws -> URL {
        var arm9 = ARMProgram()
        arm9.emit(0xEE11_0F10)                 // mrc p15, 0, r0, c1, c0, 0
        arm9.emit(0xE3C0_0004)                 // bic r0, r0, #4: data cache off
        arm9.emit(0xEE01_0F10)                 // mcr p15, 0, r0, c1, c0, 0
        arm9.ldr(0, 0x0400_0304); arm9.ldr(1, 0x8003); arm9.emit(0xE580_1000)    // POWCNT1: LCDs, 2D engine A on top
        arm9.ldr(0, 0x0400_0240); arm9.emit(0xE3A0_1080); arm9.emit(0xE5C0_1000) // VRAMCNT_A: bank A to the LCD
        arm9.ldr(0, 0x0400_0000); arm9.ldr(1, 0x0002_0000); arm9.emit(0xE580_1000) // DISPCNT: show VRAM A
        let main = arm9.here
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
        for (name, size, insets, full) in shapes {
            let l = SkinLayout(size: size, insets: insets, platform: .nds, fullScreen: full)
            XCTAssertEqual(l.screen.width / l.screen.height, 2.0 / 3.0, accuracy: 0.01, name)
            XCTAssertTrue(l.hasFaceDiamond && l.hasShoulders && l.hasTouchScreen, name)
            XCTAssertTrue(l.bounds.contains(l.screen.insetBy(dx: 0.5, dy: 0.5)), "\(name): screen off the display")
            // At least as tall as the SNES picture: two screens need the room.
            let snes = SkinLayout(size: size, insets: insets, platform: .snes, fullScreen: full)
            XCTAssertGreaterThanOrEqual(l.screen.height, snes.screen.height, name)
            let named: [(String, CGRect)] = [("dpad", l.dpad), ("a", l.a), ("b", l.b), ("x", l.x), ("y", l.y),
                                             ("l", l.l), ("r", l.r), ("select", l.select), ("start", l.start),
                                             ("menu", l.menu), ("home", l.home)]
            for (i, (first, a)) in named.enumerated() {
                XCTAssertFalse(a.isEmpty, "\(name): no \(first)")
                XCTAssertTrue(l.bounds.contains(a), "\(name): \(first) off the display")
                for (second, b) in named[(i + 1)...] where !(Set(["a", "b", "x", "y"]).isSuperset(of: [first, second])) {
                    XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                }
                // Off the touch screen unless in full screen, so touches there reach the game.
                if !full {
                    XCTAssertFalse(a.intersects(l.touchScreen), "\(name): \(first) over the touch screen")
                }
            }
        }
    }

    func testTouchScreenIsTheLowerHalfAndMapsToItsPixels() {
        let l = SkinLayout(size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                           platform: .nds)
        let t = l.touchScreen
        XCTAssertEqual(t.minY, l.screen.midY, accuracy: 0.01)
        XCTAssertEqual(t.maxY, l.screen.maxY, accuracy: 0.01)
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.minX, y: t.minY))! == (0, 0))
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.maxX - 0.01, y: t.maxY - 0.01))! == (255, 191))
        let middle = l.touchScreenPixel(at: CGPoint(x: t.midX, y: t.midY))!
        XCTAssertTrue((127...128).contains(middle.x) && (95...96).contains(middle.y))
        XCTAssertNil(l.touchScreenPixel(at: CGPoint(x: t.midX, y: t.minY - 1)), "the top screen isn't touch-sensitive")
        let snes = SkinLayout(size: CGSize(width: 466, height: 678), insets: .zero, platform: .snes)
        XCTAssertTrue(snes.touchScreen.isEmpty)
        XCTAssertNil(snes.touchScreenPixel(at: CGPoint(x: snes.screen.midX, y: snes.screen.midY)))
    }
}
