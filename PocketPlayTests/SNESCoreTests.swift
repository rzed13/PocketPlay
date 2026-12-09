// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import XCTest
@testable import PocketPlay

/// The SNES core (bsnes) with PocketPlay's own sound-CPU boot program. The test
/// cartridge is generated here: a few bytes of our own code, no game.
final class SNESCoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    /// A 32 KB LoROM cartridge with 2 KB of battery RAM. Its program uses the
    /// standard upload handshake to send a 5-byte program to the sound CPU
    /// (`mov $F6,#$5A; bra *`) and start it, waits until the sound CPU shows
    /// $5A on port 2, then writes 5A A5 to the start of battery RAM. So the save
    /// only appears if the boot program in ipl.h works.
    private func makeROM(name: String = "test.sfc", copierHeader: Bool = false) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        let program: [UInt8] = [
            0x78, 0x18, 0xFB, 0xE2, 0x30,             // sei; clc; xce; sep #$30
            0xAD, 0x40, 0x21, 0xC9, 0xAA, 0xD0, 0xF9, // wait for $AA on port 0
            0xAD, 0x41, 0x21, 0xC9, 0xBB, 0xD0, 0xF2, // and $BB on port 1
            0xA9, 0x00, 0x8D, 0x42, 0x21, 0xA9, 0x02, 0x8D, 0x43, 0x21, // address $0200
            0xA9, 0x01, 0x8D, 0x41, 0x21,             // a block follows
            0xA9, 0xCC, 0x8D, 0x40, 0x21,             // kick $CC
            0xCD, 0x40, 0x21, 0xD0, 0xFB,             // wait for the echo
            0xA2, 0x00,                               // ldx #0
            0xBD, 0x00, 0x81, 0x8D, 0x41, 0x21,       // loop: data
            0x8A, 0x8D, 0x40, 0x21,                   //       index
            0xCD, 0x40, 0x21, 0xD0, 0xFB,             //       wait for the echo
            0xE8, 0xE0, 0x05, 0xD0, 0xEC,             //       inx; cpx #5; bne loop
            0xA9, 0x00, 0x8D, 0x42, 0x21, 0xA9, 0x02, 0x8D, 0x43, 0x21, // address $0200
            0xA9, 0x00, 0x8D, 0x41, 0x21,             // start it
            0xA9, 0x06, 0x8D, 0x40, 0x21,             // kick: last index + 2
            0xCD, 0x40, 0x21, 0xD0, 0xFB,             // wait for the echo
            0xAD, 0x42, 0x21, 0xC9, 0x5A, 0xD0, 0xF9, // wait for $5A from the sound CPU
            0xA9, 0x5A, 0x8F, 0x00, 0x00, 0x70,       // battery RAM: 5A
            0xA9, 0xA5, 0x8F, 0x01, 0x00, 0x70,       //              A5
            0x9C, 0x21, 0x21,                         // colour 0 (the backdrop)
            0xA9, 0x1F, 0x8D, 0x22, 0x21, 0x9C, 0x22, 0x21, // pure red: $001F
            0xA9, 0x0F, 0x8D, 0x00, 0x21,             // screen on, full brightness
            0x80, 0xFE,                               // bra *
        ]
        rom.replaceSubrange(0..<program.count, with: program)
        rom.replaceSubrange(0x100..<0x105, with: [0x8F, 0x5A, 0xF6, 0x2F, 0xFE])   // the sound program
        let title = Array("PPTEST SNES".utf8)
        rom.replaceSubrange(0x7FC0..<(0x7FC0 + 21), with: title + [UInt8](repeating: 0x20, count: 21 - title.count))
        rom[0x7FD5] = 0x20   // LoROM
        rom[0x7FD6] = 0x02   // ROM, RAM and battery
        rom[0x7FD7] = 0x05   // 32 KB
        rom[0x7FD8] = 0x01   // 2 KB RAM
        rom[0x7FD9] = 0x01   // North America (60 Hz)
        rom[0x7FFC] = 0x00; rom[0x7FFD] = 0x80   // reset vector: $8000
        rom.replaceSubrange(0x7FDC..<0x7FE0, with: [0xFF, 0xFF, 0x00, 0x00])
        let sum = rom.reduce(0) { ($0 + Int($1)) & 0xFFFF }
        rom.replaceSubrange(0x7FDC..<0x7FE0, with: [UInt8(~sum & 0xFF), UInt8((~sum >> 8) & 0xFF),
                                                    UInt8(sum & 0xFF), UInt8(sum >> 8)])
        let url = folder.appendingPathComponent(name)
        try Data((copierHeader ? [UInt8](repeating: 0, count: 512) : []) + rom).write(to: url)
        return url
    }

    private func create(rom: URL, save: URL) throws -> OpaquePointer {
        var message = [CChar](repeating: 0, count: 256)
        let emu = emu_create_with_core(EmulationCore.bsnes.kind, rom.path, save.path, nil, 48000, &message, message.count)
        return try XCTUnwrap(emu, String(cString: message))
    }

    func testDetectsSNESGames() throws {
        XCTAssertEqual(GamePlatform.detect(romURL: try makeROM()), .snes)
        XCTAssertEqual(GamePlatform.detect(romURL: try makeROM(name: "headered.smc", copierHeader: true)), .snes)
        // The header decides, not the name.
        XCTAssertEqual(GamePlatform.detect(romURL: try makeROM(name: "named-wrong.gba")), .snes)
        XCTAssertEqual(GamePlatform(fileExtension: "SFC"), .snes)
        XCTAssertEqual(GamePlatform(fileExtension: "smc"), .snes)
        let junk = folder.appendingPathComponent("junk.sfc")
        try Data(repeating: 0xFF, count: 0x8000).write(to: junk)
        XCTAssertNil(GamePlatform.detect(romURL: junk))
    }

    func testSoundBootProgramRunsUploadedCodeAndSaveIsWritten() throws {
        let save = folder.appendingPathComponent("game.srm")
        let emu = try create(rom: try makeROM(), save: save)
        XCTAssertEqual(emu_core_kind(emu), EmuCoreBSNES)
        XCTAssertEqual(emu_platform(emu), EmuPlatformSNES)
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(emu, &width, &height)
        XCTAssertEqual(width, 256)
        XCTAssertEqual(height, 224)
        XCTAssertEqual(emu_frames_per_second(emu), 60.1, accuracy: 0.05)
        var title = [CChar](repeating: 0, count: 32)
        emu_game_title(emu, &title, title.count)
        XCTAssertEqual(String(cString: title), "PPTEST SNES")

        var audio = [Int16](repeating: 0, count: 8192)
        var frames = 0
        for _ in 0..<60 {
            emu_run_frame(emu)
            frames += emu_read_audio(emu, &audio, 4096)
        }
        XCTAssertEqual(Double(frames), 48000 * 60 / 60.1, accuracy: 800, "a second of 48 kHz sound")
        XCTAssertTrue(emu_flush_save(emu))
        let data = try Data(contentsOf: save)
        XCTAssertEqual(data.count, 2048)
        XCTAssertEqual(Array(data.prefix(2)), [0x5A, 0xA5], "the sound CPU never ran the uploaded program")
        emu_destroy(emu)

        // Reopened, the game finds its save.
        let again = try create(rom: try makeROM(), save: save)
        emu_run_frame(again)
        emu_destroy(again)
        XCTAssertEqual(Array(try Data(contentsOf: save).prefix(2)), [0x5A, 0xA5])
    }

    func testColoursComeOutAsRedGreenBlue() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("c.srm"))
        defer { emu_destroy(emu) }
        for _ in 0..<30 { emu_run_frame(emu) }
        let pixels = try XCTUnwrap(emu_framebuffer(emu))
        let middle = pixels[112 * 256 + 128]
        XCTAssertEqual(middle & 0xFF, 0xFF, "red")
        XCTAssertEqual((middle >> 8) & 0xFF, 0, "green")
        XCTAssertEqual((middle >> 16) & 0xFF, 0, "blue")
    }

    func testStatesSaveAndLoad() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("s.srm"))
        defer { emu_destroy(emu) }
        for _ in 0..<10 { emu_run_frame(emu) }
        let state = folder.appendingPathComponent("1.state")
        XCTAssertTrue(emu_save_state(emu, state.path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: state.path + ".write"))
        for _ in 0..<10 { emu_run_frame(emu) }
        XCTAssertTrue(emu_load_state(emu, state.path))
        emu_run_frame(emu)
        XCTAssertFalse(emu_load_state(emu, folder.appendingPathComponent("missing.state").path))
    }

    func testOnlyOneSNESGameAtATime() throws {
        let first = try create(rom: try makeROM(), save: folder.appendingPathComponent("a.srm"))
        var message = [CChar](repeating: 0, count: 256)
        let second = emu_create_with_core(EmulationCore.bsnes.kind, try makeROM(name: "b.sfc").path,
                                          folder.appendingPathComponent("b.srm").path, nil, 48000, &message, message.count)
        XCTAssertNil(second)
        emu_destroy(first)
        let third = try create(rom: try makeROM(name: "c.sfc"), save: folder.appendingPathComponent("c.srm"))
        emu_destroy(third)
    }

    func testSNESUsesBsnesAndHasFourFaceButtons() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "SNESCoreTests-\(UUID())"))
        XCTAssertEqual(CoreSetting.core(for: .snes, defaults: defaults), .bsnes)
        defaults.set("mgba", forKey: CoreSetting.key(for: .snes))
        XCTAssertEqual(CoreSetting.core(for: .snes, defaults: defaults), .bsnes)
        XCTAssertEqual(EmulationCore.bsnes.name, "bsnes")
        XCTAssertEqual(EmulationCore.bsnes.version, "115")
        XCTAssertTrue(GamePlatform.snes.hasFourFaceButtons)
        XCTAssertFalse(GamePlatform.gba.hasFourFaceButtons)
    }

    /// Gamepads: X and Y press X and Y on the SNES, and stay Select and Start on the handhelds.
    func testGamepadFaceButtonsFollowTheConsole() {
        let pad = ControllerMapping.defaultGamepad
        XCTAssertEqual(pad.resolve(["buttonY"], previous: []).buttons, [.start])
        XCTAssertEqual(pad.resolve(["buttonX"], previous: []).buttons, [.select])
        XCTAssertEqual(pad.resolve(["buttonY"], previous: [], fourFaceButtons: true).buttons, [.x])
        XCTAssertEqual(pad.resolve(["buttonX"], previous: [], fourFaceButtons: true).buttons, [.y])
        XCTAssertEqual(pad.resolve(["buttonOptions"], previous: [], fourFaceButtons: true).buttons, [.select])
        // Start would have no button left: Menu becomes Start, and Home opens the game menu.
        let menu = pad.resolve(["buttonMenu"], previous: [], fourFaceButtons: true)
        XCTAssertEqual(menu.buttons, [.start])
        XCTAssertTrue(menu.justPressed.isEmpty)
        XCTAssertEqual(pad.resolve(["buttonHome"], previous: [], fourFaceButtons: true).justPressed, [.menu])
        XCTAssertEqual(pad.resolve(["buttonMenu"], previous: []).justPressed, [.menu])
    }
}

extension SNESCoreTests {
    func testStatesInMemoryAndCheats() throws {
        let emu = try create(rom: try makeROM(), save: folder.appendingPathComponent("m.srm"))
        defer { emu_destroy(emu) }
        for _ in 0..<5 { emu_run_frame(emu) }
        var size = 0
        let raw = try XCTUnwrap(emu_save_state_to_memory(emu, &size))
        let state = Data(bytesNoCopy: raw, count: size, deallocator: .free)
        for _ in 0..<5 { emu_run_frame(emu) }
        XCTAssertTrue(state.withUnsafeBytes { emu_load_state_from_memory(emu, $0.bindMemory(to: UInt8.self).baseAddress, size) })
        emu_run_frame(emu)

        let codes = ["7e0010=42", "7e0011=00?01\n7e0012=03", "zz=1", ""]
        var accepted = [Bool](repeating: false, count: codes.count)
        var pointers = codes.map { UnsafePointer<CChar>(strdup($0)) }
        defer { pointers.forEach { free(UnsafeMutablePointer(mutating: $0)) } }
        pointers.withUnsafeMutableBufferPointer { buffer in
            buffer.baseAddress!.withMemoryRebound(to: UnsafePointer<CChar>?.self, capacity: buffer.count) {
                emu_set_cheats(emu, $0, codes.count, &accepted)
            }
        }
        XCTAssertEqual(accepted, [true, true, false, false])
        emu_run_frame(emu)
    }
}
