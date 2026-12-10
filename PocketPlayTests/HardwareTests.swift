// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import EmuCore
@testable import PocketPlay

/// Tilt, rumble, the DS microphone, Battery Saver and the user guide.
final class HardwareTests: XCTestCase {
    private var folder: URL!
    private var defaults: UserDefaults!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defaults = UserDefaults(suiteName: "HardwareTests-\(UUID().uuidString)")
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: folder)
    }

    // MARK: Motion

    func testTiltFollowsTheWayTheAppIsTurned() {
        // Right edge of the phone down: gravity toward its right edge (+x).
        func across(_ orientation: UIInterfaceOrientation) -> (x: Double, y: Double) {
            MotionMapper.screenAxes(x: 1, y: 0, orientation: orientation)
        }
        XCTAssertEqual(across(.portrait).x, 1)
        XCTAssertEqual(across(.portrait).y, 0)
        XCTAssertEqual(across(.portraitUpsideDown).x, -1)
        // Landscape with the phone's top on the left: its right edge is the screen's top.
        XCTAssertEqual(across(.landscapeRight).y, 1)
        XCTAssertEqual(across(.landscapeRight).x, 0)
        XCTAssertEqual(across(.landscapeLeft).y, -1)
        // The phone's top edge down, in each landscape: toward the screen's left, then right.
        XCTAssertEqual(MotionMapper.screenAxes(x: 0, y: 1, orientation: .landscapeRight).x, -1)
        XCTAssertEqual(MotionMapper.screenAxes(x: 0, y: 1, orientation: .landscapeLeft).x, 1)
    }

    func testTiltIsMeasuredFromTheLevelAndCapped() {
        // Held at a reading angle (gravity half down the screen): that's level.
        let level = MotionMapper.screenAxes(x: 0, y: -0.5, orientation: .portrait)
        let still = MotionMapper.tilt(x: 0, y: -0.5, orientation: .portrait, level: level)
        XCTAssertEqual(still.x, 0, accuracy: 1e-9)
        XCTAssertEqual(still.y, 0, accuracy: 1e-9)
        let tipped = MotionMapper.tilt(x: 0.3, y: -0.2, orientation: .portrait, level: level)
        XCTAssertEqual(tipped.x, 0.3, accuracy: 1e-9)
        XCTAssertEqual(tipped.y, 0.3, accuracy: 1e-9)
        let far = MotionMapper.tilt(x: 1, y: 1, orientation: .portrait, level: (-1, -1))
        XCTAssertEqual(far.x, 1)
        XCTAssertEqual(far.y, 1)
    }

    /// A GBA game with a tilt sensor reads the motion given to it; turned off it reads level.
    func testTiltCartridgeReadsTheMotion() throws {
        let rom = try makeGBATiltROM()
        var message = [CChar](repeating: 0, count: 256)
        let emu = try XCTUnwrap(emu_create_with_core(EmulationCore.mgba.kind, rom.path, folder.appendingPathComponent("t.sav").path,
                                                     nil, 48000, &message, message.count), String(cString: message))
        defer { emu_destroy(emu) }
        XCTAssertEqual(GameSensors(rawValue: emu_sensors(emu)), [.tilt])
        func reading() -> (x: Int, y: Int) {
            for _ in 0..<2 { emu_run_frame(emu) }
            return (Int(readIWRAM(emu, 0)), Int(readIWRAM(emu, 2)))
        }
        emu_set_motion(emu, 0, 0, 0)
        let level = reading()
        emu_set_motion(emu, 0.5, 0, 0)
        let right = reading()
        emu_set_motion(emu, 0, 0.5, 0)
        let up = reading()
        XCTAssertNotEqual(level.x, right.x, "tilting right changes x")
        XCTAssertEqual(level.y, right.y)
        XCTAssertNotEqual(level.y, up.y, "tilting up changes y")
        XCTAssertEqual(level.x, up.x)
    }

    // MARK: Rumble

    func testRumbleGoesToTheControllerThenThePhone() {
        XCTAssertEqual(RumbleRouter.target(enabled: false, controllerHasHaptics: true, phoneHasHaptics: true), .none)
        XCTAssertEqual(RumbleRouter.target(enabled: true, controllerHasHaptics: true, phoneHasHaptics: true), .controller)
        XCTAssertEqual(RumbleRouter.target(enabled: true, controllerHasHaptics: false, phoneHasHaptics: true), .phone)
        XCTAssertEqual(RumbleRouter.target(enabled: true, controllerHasHaptics: false, phoneHasHaptics: false), .none)
    }

    func testRumbleSettingsDefaultOnMicOff() {
        XCTAssertTrue(HardwareSettings.isOn(HardwareSettings.motionKey, defaults))
        XCTAssertTrue(HardwareSettings.isOn(HardwareSettings.rumbleKey, defaults))
        XCTAssertTrue(HardwareSettings.isOn(HardwareSettings.batterySaverKey, defaults))
        XCTAssertFalse(HardwareSettings.isOn(HardwareSettings.dsMicKey, defaults))
        XCTAssertFalse(HardwareSettings.isOn(HardwareSettings.blowButtonKey, defaults))
        defaults.set(false, forKey: HardwareSettings.rumbleKey)
        XCTAssertFalse(HardwareSettings.isOn(HardwareSettings.rumbleKey, defaults))
    }

    func testRumbleGateHoldsThroughShortGaps() {
        var gate = RumbleGate()
        XCTAssertEqual(gate.frame(level: 1), true)
        XCTAssertNil(gate.frame(level: 1))
        XCTAssertNil(gate.frame(level: 0))
        XCTAssertNil(gate.frame(level: 0))
        XCTAssertNil(gate.frame(level: 1), "a pulse within the gap keeps it going")
        for _ in 0..<(RumbleGate.quietFrames - 1) { XCTAssertNil(gate.frame(level: 0)) }
        XCTAssertEqual(gate.frame(level: 0), false)
        XCTAssertNil(gate.frame(level: 0))
    }

    /// Game Boy rumble cartridges (MBC5 + rumble) on both Game Boy cores.
    func testGameBoyRumbleCartridgeBuzzes() throws {
        for core in [EmulationCore.mgba, .sameboy] {
            let rom = try makeGBROM(cartType: 0x1C, code: [
                0x3E, 0x08, 0xEA, 0x00, 0x40,   // ld a, $08; ld ($4000), a: motor on
                0x18, 0xF9,                     // jr back
            ], name: "rumble-\(core.rawValue)")
            var message = [CChar](repeating: 0, count: 256)
            let emu = try XCTUnwrap(emu_create_with_core(core.kind, rom.path, folder.appendingPathComponent("\(core.rawValue).sav").path,
                                                         EmulationCore.bootROMFolder?.path, 48000, &message, message.count),
                                    String(cString: message))
            XCTAssertEqual(GameSensors(rawValue: emu_sensors(emu)), [.rumble], core.rawValue)
            // SameBoy plays the boot animation first.
            for _ in 0..<240 { emu_run_frame(emu) }
            _ = emu_take_rumble(emu)
            emu_run_frame(emu)
            XCTAssertGreaterThan(emu_take_rumble(emu), 0.5, core.rawValue)
            emu_destroy(emu)
        }
        // A plain cartridge has nothing extra and never buzzes.
        let plain = try makeGBROM(cartType: 0x00, code: [0x18, 0xFE], name: "plain")
        var message = [CChar](repeating: 0, count: 256)
        let emu = try XCTUnwrap(emu_create_with_core(EmulationCore.mgba.kind, plain.path, folder.appendingPathComponent("p.sav").path,
                                                     nil, 48000, &message, message.count))
        XCTAssertEqual(emu_sensors(emu), 0)
        emu_run_frame(emu)
        XCTAssertEqual(emu_take_rumble(emu), 0)
        emu_destroy(emu)
        // MBC7 (the tilt cartridge) is seen as tilt.
        let tilt = try makeGBROM(cartType: 0x22, code: [0x18, 0xFE], name: "mbc7")
        let mbc7 = try XCTUnwrap(emu_create_with_core(EmulationCore.mgba.kind, tilt.path, folder.appendingPathComponent("m.sav").path,
                                                      nil, 48000, &message, message.count))
        XCTAssertEqual(GameSensors(rawValue: emu_sensors(mbc7)), [.tilt])
        emu_destroy(mbc7)
    }

    // MARK: Microphone

    private struct FakePermission: MicPermissionSource {
        var status: MicPermission
        var answer: Bool
        func request(_ done: @escaping (Bool) -> Void) { done(answer) }
    }

    func testMicrophoneSettingAsksThenRemembers() {
        XCTAssertEqual(MicSetup.turningOn(permission: .undetermined), .ask)
        XCTAssertEqual(MicSetup.turningOn(permission: .granted), .on)
        XCTAssertEqual(MicSetup.turningOn(permission: .denied), .blocked)

        var step: MicSetup.Step?
        MicSetup.enable(using: FakePermission(status: .undetermined, answer: true), defaults: defaults) { step = $0 }
        XCTAssertEqual(step, .on)
        XCTAssertTrue(HardwareSettings.isOn(HardwareSettings.dsMicKey, defaults))

        MicSetup.enable(using: FakePermission(status: .undetermined, answer: false), defaults: defaults) { step = $0 }
        XCTAssertEqual(step, .blocked)
        XCTAssertFalse(HardwareSettings.isOn(HardwareSettings.dsMicKey, defaults))

        MicSetup.enable(using: FakePermission(status: .denied, answer: true), defaults: defaults) { step = $0 }
        XCTAssertEqual(step, .blocked, "a refusal isn't asked again; it points to the Settings app")
        XCTAssertFalse(HardwareSettings.isOn(HardwareSettings.dsMicKey, defaults))
    }

    func testMicrophoneListensOnlyForAPlayingDSGame() {
        XCTAssertTrue(MicSetup.listens(enabled: true, permission: .granted, isDS: true, playing: true))
        XCTAssertFalse(MicSetup.listens(enabled: false, permission: .granted, isDS: true, playing: true))
        XCTAssertFalse(MicSetup.listens(enabled: true, permission: .denied, isDS: true, playing: true))
        XCTAssertFalse(MicSetup.listens(enabled: true, permission: .undetermined, isDS: true, playing: true))
        XCTAssertFalse(MicSetup.listens(enabled: true, permission: .granted, isDS: false, playing: true))
        XCTAssertFalse(MicSetup.listens(enabled: true, permission: .granted, isDS: true, playing: false))
    }

    func testTestsNeverRecord() {
        // Even allowed and wanted, the microphone stays closed under tests.
        let mic = MicInput(permission: FakePermission(status: .granted, answer: true))
        mic.setWanted(true)
        XCTAssertFalse(mic.isListening)
        var got = 0
        mic.drain { got += $0.count }
        XCTAssertEqual(got, 0)
    }

    // MARK: Battery Saver

    func testBatterySaverPolicy() {
        XCTAssertFalse(BatterySaver.isActive(lowPower: false, enabled: true))
        XCTAssertFalse(BatterySaver.isActive(lowPower: true, enabled: false))
        XCTAssertTrue(BatterySaver.isActive(lowPower: true, enabled: true))
        XCTAssertEqual(BatterySaver.resolution(requested: 3, active: true), 1)
        XCTAssertEqual(BatterySaver.resolution(requested: 3, active: false), 3)
        XCTAssertEqual(BatterySaver.maxSpeed(active: true), 2)
        XCTAssertEqual(BatterySaver.maxSpeed(active: false), EmulatorSession.speeds.last)
        // The menu's fast forward steps 1 → 2 → 1 while saving, 1 → 2 → 4 → 1 otherwise.
        XCTAssertEqual(EmulatorSession.nextSpeed(after: 1, fastest: 2), 2)
        XCTAssertEqual(EmulatorSession.nextSpeed(after: 2, fastest: 2), 1)
        XCTAssertEqual(EmulatorSession.nextSpeed(after: 4, fastest: 2), 1)
        XCTAssertEqual(EmulatorSession.nextSpeed(after: 2, fastest: 4), 4)
        XCTAssertEqual(EmulatorSession.nextSpeed(after: 4, fastest: 4), 1)
    }

    // MARK: User guide

    func testGuideShowsOnce() {
        XCTAssertTrue(UserGuide.shouldShow(defaults))
        UserGuide.markShown(defaults)
        XCTAssertFalse(UserGuide.shouldShow(defaults))
    }

    func testGuideCoversEverythingInPlainWords() {
        let text = UserGuide.pages.flatMap { [$0.title] + $0.points }.joined(separator: " ")
        for topic in ["ROMs", "Saves", "States", ".zip", ".7z", "Patches", "Delete Save", "iCloud", "Google Drive",
                      "Download All", "Menu", "Home", "rewind", "fast forward", "cheats", "Edit Layout", "controllers",
                      "Link Cable", "Nearby Phone", "Tilt", "Rumble", "microphone", "Blow Button", "Low Power Mode",
                      "3DS", "unencrypted", "below full speed"] {
            XCTAssertTrue(text.localizedCaseInsensitiveContains(topic), "the guide mentions \(topic)")
        }
        XCTAssertFalse(text.localizedCaseInsensitiveContains("nintendo"))
        XCTAssertEqual(Set(UserGuide.pages.map(\.id)).count, UserGuide.pages.count)
    }

    // MARK: Test games

    private func makeGBROM(cartType: UInt8, code: [UInt8], name: String) throws -> URL {
        var rom = [UInt8](repeating: 0, count: 0x8000)
        rom[0x100...0x103] = [0x00, 0xC3, 0x50, 0x01]
        rom[0x104...0x107] = [0xCE, 0xED, 0x66, 0x66]
        for (i, c) in "HWTEST".utf8.enumerated() { rom[0x134 + i] = c }
        rom[0x147] = cartType
        rom[0x149] = cartType == 0x22 ? 0 : 0x02   // 8 KB of cartridge RAM, except MBC7's own
        rom.replaceSubrange(0x150..<(0x150 + code.count), with: code)
        var check: UInt8 = 0
        for i in 0x134...0x14C { check = check &- rom[i] &- 1 }
        rom[0x14D] = check
        let url = folder.appendingPathComponent("\(name).gb")
        try Data(rom).write(to: url)
        return url
    }

    /// A GBA game with a tilt sensor (game code "KHP", which mGBA knows has one): it
    /// reads the sensor over and over and keeps x and y at the start of IWRAM.
    private func makeGBATiltROM() throws -> URL {
        var words: [UInt32] = []
        func ldr(_ rd: UInt32, _ value: UInt32) {   // mov, then orr a byte at a time (ARMv4 has no movw)
            words.append(0xE3A0_0000 | (rd << 12))
            for k in 0..<4 {
                let byte = (value >> (8 * UInt32(k))) & 0xFF
                guard byte != 0 else { continue }
                let rotate = UInt32((32 - 8 * k) % 32 / 2)
                words.append(0xE380_0000 | (rd << 16) | (rd << 12) | (rotate << 8) | byte)
            }
        }
        ldr(0, 0x0E00_8000)             // the sensor, in the save area
        ldr(4, 0x0300_0000)             // IWRAM
        let loop = words.count
        words.append(0xE3A0_1055)       // mov r1, #0x55
        words.append(0xE5C0_1000)       // strb r1, [r0]       ($8000 = $55)
        ldr(2, 0x0E00_8100)
        words.append(0xE3A0_10AA)       // mov r1, #0xAA
        words.append(0xE5C2_1000)       // strb r1, [r2]       ($8100 = $AA): take a reading
        ldr(2, 0x0E00_8200)
        words.append(0xE5D2_1000)       // ldrb r1, [r2]       x low
        words.append(0xE5D2_3100)       // ldrb r3, [r2, #0x100] x high ($8300)
        words.append(0xE203_300F)       // and r3, r3, #0xF
        words.append(0xE181_1403)       // orr r1, r1, r3, lsl #8
        words.append(0xE1C4_10B0)       // strh r1, [r4]
        words.append(0xE5D2_1200)       // ldrb r1, [r2, #0x200] y low ($8400)
        words.append(0xE5D2_3300)       // ldrb r3, [r2, #0x300] y high ($8500)
        words.append(0xE181_1403)       // orr r1, r1, r3, lsl #8
        words.append(0xE1C4_10B2)       // strh r1, [r4, #2]
        let back = loop - (words.count + 2)
        words.append(0xEA00_0000 | (UInt32(bitPattern: Int32(back)) & 0x00FF_FFFF))   // b loop

        var rom = [UInt8](repeating: 0, count: 0x400)
        let branch = UInt32(0xEA00_0000 | ((0xC0 - 8) / 4))   // b to the code after the header
        for i in 0..<4 { rom[i] = UInt8(truncatingIfNeeded: branch >> (8 * i)) }
        for (i, c) in "TILTTEST".utf8.enumerated() { rom[0xA0 + i] = c }
        for (i, c) in "KHPJ01".utf8.enumerated() { rom[0xAC + i] = c }
        rom[0xB2] = 0x96
        var check: UInt8 = 0
        for i in 0xA0...0xBC { check = check &- rom[i] }
        rom[0xBD] = check &- 0x19
        for (n, word) in words.enumerated() {
            for i in 0..<4 { rom[0xC0 + n * 4 + i] = UInt8(truncatingIfNeeded: word >> (8 * i)) }
        }
        let url = folder.appendingPathComponent("tilt.gba")
        try Data(rom).write(to: url)
        return url
    }

    private func readIWRAM(_ emu: OpaquePointer, _ offset: Int) -> UInt16 {
        var bytes = [UInt8](repeating: 0, count: 2)
        _ = emu_read_memory(emu, UInt32(0x0300_0000 + offset), &bytes, 2)
        return UInt16(bytes[0]) | UInt16(bytes[1]) << 8
    }
}
