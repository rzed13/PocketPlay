// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import simd
import XCTest
@testable import PocketPlay

/// The 3DS core (Azahar), run on "PocketPlay Smoke.3dsx", the small test program
/// built from Fixtures/3ds/smoke.c. It shows, on the top screen, a colour for the
/// held button (left half) and the circle pad's position (right half), and on the
/// bottom screen a white square where it's touched.
final class ThreeDSCoreTests: XCTestCase {
    private var folder: URL!

    override func setUpWithError() throws {
        folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        emu_set_3ds_options(folder.appendingPathComponent("3DS").path)
    }

    override func tearDownWithError() throws {
        emu_set_3ds_options(nil)
        try? FileManager.default.removeItem(at: folder)
    }

    private func smokeProgram(name: String = "smoke.3dsx") throws -> URL {
        let bundled = try XCTUnwrap(Bundle(for: Self.self).url(forResource: "PocketPlay Smoke", withExtension: "3dsx"))
        let url = folder.appendingPathComponent(name)
        try FileManager.default.copyItem(at: bundled, to: url)
        return url
    }

    private func create(rom: URL, save: URL) throws -> OpaquePointer {
        #if targetEnvironment(simulator)
        // The simulator's Metal can't do what MoltenVK needs for Azahar's renderer
        // (linear textures on shared buffers), so the core runs on devices only.
        throw XCTSkip("The 3DS core needs a real device")
        #endif
        var message = [CChar](repeating: 0, count: 256)
        let emu = emu_create_with_core(EmulationCore.azahar.kind, rom.path, save.path, nil, 48000, &message, message.count)
        return try XCTUnwrap(emu, String(cString: message))
    }

    /// R, G, B of a pixel of the 400x480 frame.
    private func pixel(_ emu: OpaquePointer, _ x: Int, _ y: Int) throws -> [UInt32] {
        let p = try XCTUnwrap(emu_framebuffer(emu))[y * 400 + x]
        return [p & 0xFF, (p >> 8) & 0xFF, (p >> 16) & 0xFF]
    }

    private func run(_ emu: OpaquePointer, _ frames: Int) { for _ in 0..<frames { emu_run_frame(emu) } }

    func testDetectsThreeDSPrograms() throws {
        let program = try smokeProgram()
        XCTAssertEqual(GamePlatform.detect(romURL: program), .n3ds)
        for ext in ["3ds", "CCI", "cxi", "cia", "3dsx"] {
            XCTAssertEqual(GamePlatform(fileExtension: ext), .n3ds, ext)
        }
        // A file named like a 3DS game that isn't one isn't taken.
        let junk = folder.appendingPathComponent("junk.3ds")
        try Data(repeating: 0x5A, count: 4096).write(to: junk)
        XCTAssertNotEqual(GamePlatform.detect(romURL: junk), .n3ds)
    }

    func testRunsShowsBothScreensAndTakesKeysCirclePadAndTouch() throws {
        let emu = try create(rom: try smokeProgram(), save: folder.appendingPathComponent("game.sav"))
        defer { emu_destroy(emu) }
        XCTAssertEqual(emu_core_kind(emu), EmuCoreAzahar)
        XCTAssertEqual(emu_platform(emu), EmuPlatform3DS)
        var width: UInt32 = 0, height: UInt32 = 0
        emu_video_size(emu, &width, &height)
        XCTAssertEqual([width, height], [400, 480], "both screens, top above bottom")
        XCTAssertEqual(emu_frames_per_second(emu), 59.83, accuracy: 0.1)

        var audio = [Int16](repeating: 0, count: 8192)
        var frames = 0
        for _ in 0..<60 {
            emu_run_frame(emu)
            frames += emu_read_audio(emu, &audio, 4096)
        }
        // The test program never starts the sound processor, so there's nothing to hear yet.
        XCTAssertLessThanOrEqual(frames, 60 * 4096)
        XCTAssertEqual(try pixel(emu, 100, 120), [0x20, 0x20, 0x20], "grey with no button held")
        let centre = try pixel(emu, 300, 120)
        XCTAssertEqual(Double(centre[0]), 128, accuracy: 4, "circle pad at rest")
        XCTAssertEqual(Double(centre[1]), 128, accuracy: 4)
        // The frame counter in the top rows moves on.
        let before = try pixel(emu, 200, 4)[0]
        run(emu, 3)
        XCTAssertNotEqual(try pixel(emu, 200, 4)[0], before)

        for (key, colour) in [(EmuKeyA, [0xFF, 0xFF, 0xFF]), (EmuKeyB, [0xFF, 0, 0]),
                              (EmuKeyX, [0, 0xFF, 0]), (EmuKeyY, [0, 0, 0xFF])] as [(EmuKey, [UInt32])] {
            emu_set_keys(emu, UInt32(key.rawValue))
            run(emu, 4)
            XCTAssertEqual(try pixel(emu, 100, 120), colour, "\(key)")
        }
        emu_set_keys(emu, 0)

        emu_set_analog(emu, 1, 1)   // right and up
        run(emu, 4)
        let pushed = try pixel(emu, 300, 120)
        XCTAssertGreaterThan(pushed[0], 170, "right")
        XCTAssertGreaterThan(pushed[1], 170, "up")
        emu_set_analog(emu, -1, 0)
        run(emu, 4)
        XCTAssertLessThan(try pixel(emu, 300, 120)[0], 90, "left")
        emu_set_analog(emu, 0, 0)

        // The bottom screen is 320x240, centred below the top one: x 40-359, y 240-479.
        XCTAssertEqual(try pixel(emu, 200, 360), [0, 0, 0])
        emu_touch(emu, 160, 120)
        run(emu, 4)
        XCTAssertEqual(try pixel(emu, 200, 360), [0xFF, 0xFF, 0xFF], "square under the pen")
        XCTAssertEqual(try pixel(emu, 100, 300), [0, 0, 0], "and nowhere else")
        emu_touch(emu, 10, 230)
        run(emu, 4)
        XCTAssertEqual(try pixel(emu, 50, 470), [0xFF, 0xFF, 0xFF], "near the bottom-left corner")
        emu_release_touch(emu)
        run(emu, 4)
        XCTAssertEqual(try pixel(emu, 50, 470), [0, 0, 0])
        XCTAssertTrue(emu_flush_save(emu))
    }

    func testStatesSaveAndLoad() throws {
        let emu = try create(rom: try smokeProgram(), save: folder.appendingPathComponent("s.sav"))
        defer { emu_destroy(emu) }
        run(emu, 20)
        let state = folder.appendingPathComponent("1.state")
        XCTAssertTrue(emu_save_state(emu, state.path))
        let counter = try pixel(emu, 200, 4)[0]
        run(emu, 10)
        XCTAssertNotEqual(try pixel(emu, 200, 4)[0], counter)
        XCTAssertTrue(emu_load_state(emu, state.path))
        run(emu, 1)
        // Back where it was: the counter carries on from the saved frame, not from later.
        let after = try pixel(emu, 200, 4)[0]
        XCTAssertLessThanOrEqual((after &- counter) & 0xFF, 4, "counter \(counter) → \(after)")
        XCTAssertFalse(emu_load_state(emu, folder.appendingPathComponent("missing.state").path))
        let junk = folder.appendingPathComponent("junk.state")
        try Data(repeating: 7, count: 1000).write(to: junk)
        XCTAssertFalse(emu_load_state(emu, junk.path))
        run(emu, 2)
        XCTAssertEqual(try pixel(emu, 100, 120), [0x20, 0x20, 0x20], "still running after a bad state")
    }

    func testOnlyOneThreeDSGameAtATime() throws {
        let first = try create(rom: try smokeProgram(), save: folder.appendingPathComponent("a.sav"))
        var message = [CChar](repeating: 0, count: 256)
        let second = emu_create_with_core(EmulationCore.azahar.kind, try smokeProgram(name: "b.3dsx").path,
                                          folder.appendingPathComponent("b.sav").path, nil, 48000, &message, message.count)
        XCTAssertNil(second)
        emu_destroy(first)
        let third = try create(rom: try smokeProgram(name: "c.3dsx"), save: folder.appendingPathComponent("c.sav"))
        emu_destroy(third)
    }

    func testThreeDSUsesAzaharAndItsControls() {
        XCTAssertEqual(EmulationCore.azahar.platforms, [.n3ds])
        XCTAssertEqual(CoreSetting.core(for: .n3ds), .azahar)
        XCTAssertTrue(GamePlatform.n3ds.hasFourFaceButtons)
        XCTAssertTrue(GamePlatform.n3ds.hasShoulders)
        XCTAssertTrue(GamePlatform.n3ds.hasTouchScreen)
        XCTAssertTrue(GamePlatform.n3ds.hasCirclePad)
        XCTAssertFalse(GamePlatform.nds.hasCirclePad)
        XCTAssertEqual(GamePlatform.n3ds.screenAspect, 5.0 / 6.0, accuracy: 0.001)
    }
}

/// The 3DS skin: both screens as large as fits, a circle pad above the d-pad,
/// touches on the lower (narrower) screen.
final class ThreeDSLayoutTests: XCTestCase {
    let shapes = PadLayoutTests().shapes

    /// Full screen: one picture, both screens stacked, see-through keys over it. (Skinned,
    /// the 3DS takes the DS's two-screen layouts: DSLayoutTests.)
    func testScreensAreLargeAndControlsStayOffThemAndEachOther() {
        for (name, size, insets, full) in shapes where full {
            let l = SkinLayout(size: size, insets: insets, platform: .n3ds, fullScreen: full)
            // Wide phones: side by side (FullScreenFillTests); the foldable: stacked.
            if size.height / size.width < 0.6 { XCTAssertEqual(l.screenParts.count, 2, name) }
            else { XCTAssertEqual(l.screen.width / l.screen.height, 5.0 / 6.0, accuracy: 0.01, name) }
            XCTAssertTrue(l.bounds.contains(l.screen.insetBy(dx: 0.5, dy: 0.5)), "\(name): screen off the display")
            XCTAssertFalse(l.circlePad.isEmpty, "\(name): no circle pad")
            let named: [(String, CGRect)] = [("circle pad", l.circlePad), ("dpad", l.dpad), ("a", l.a), ("b", l.b),
                                             ("x", l.x), ("y", l.y), ("l", l.l), ("r", l.r), ("select", l.select),
                                             ("start", l.start), ("menu", l.menu), ("home", l.home)]
            for (i, (first, a)) in named.enumerated() {
                XCTAssertFalse(a.isEmpty, "\(name): no \(first)")
                XCTAssertTrue(l.bounds.contains(a), "\(name): \(first) off the display")
                for (second, b) in named[(i + 1)...] where !(Set(["a", "b", "x", "y"]).isSuperset(of: [first, second])) {
                    XCTAssertFalse(a.intersects(b), "\(name): \(first) overlaps \(second)")
                }
                if !full {
                    XCTAssertFalse(a.intersects(l.screen), "\(name): \(first) over the screen")
                }
            }
        }
    }

    func testTouchScreenIsTheCentredLowerScreenAndMapsToItsPixels() {
        let l = SkinLayout(size: CGSize(width: 466, height: 678), insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                           platform: .n3ds)
        let t = l.touchScreen
        // Its own 4:3 screen, centred under the wide top one.
        XCTAssertEqual(t, l.lowerScreen)
        XCTAssertEqual(t.width / t.height, 4.0 / 3.0, accuracy: 0.01)
        XCTAssertGreaterThan(t.minY, l.upperScreen.maxY)
        XCTAssertEqual(t.midX, l.upperScreen.midX, accuracy: 0.5)
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.minX, y: t.minY))! == (0, 0))
        XCTAssertTrue(l.touchScreenPixel(at: CGPoint(x: t.maxX - 0.01, y: t.maxY - 0.01))! == (319, 239))
        XCTAssertNil(l.touchScreenPixel(at: CGPoint(x: t.minX - 2, y: t.midY)), "the shell beside it isn't touch-sensitive")
        XCTAssertNil(l.touchScreenPixel(at: CGPoint(x: t.midX, y: t.minY - 1)), "nor is the top screen")
    }

    func testCirclePadGivesDirectionsWithADeadZone() {
        let l = SkinLayout(size: CGSize(width: 393, height: 852), insets: UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0),
                           platform: .n3ds)
        let pad = l.circlePad
        XCTAssertEqual(l.circlePadValue(at: CGPoint(x: pad.midX + 1, y: pad.midY)), .zero, "dead zone")
        let right = l.circlePadValue(at: CGPoint(x: pad.maxX, y: pad.midY))
        XCTAssertEqual(right.x, 1, accuracy: 0.01)
        XCTAssertEqual(right.y, 0, accuracy: 0.01)
        let up = l.circlePadValue(at: CGPoint(x: pad.midX, y: pad.minY - 40))
        XCTAssertEqual(up.y, 1, accuracy: 0.01, "up is positive, and held at the edge")
        let diagonal = l.circlePadValue(at: CGPoint(x: pad.maxX + 50, y: pad.maxY + 50))
        XCTAssertLessThanOrEqual(simd_length(diagonal), 1.001)
        XCTAssertLessThan(diagonal.y, 0)
        XCTAssertTrue(SkinLayout(size: CGSize(width: 393, height: 852), insets: .zero, platform: .nds).circlePad.isEmpty)
    }
}
