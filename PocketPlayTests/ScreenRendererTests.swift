// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Metal
import XCTest
@testable import PocketPlay

/// Draws a tiny frame through the screen shaders and reads the pixels back.
final class ScreenRendererTests: XCTestCase {
    private func frame(_ rgb: [(UInt8, UInt8, UInt8)], width: Int, height: Int) -> VideoFrame {
        var bytes: [UInt8] = []
        for (r, g, b) in rgb { bytes += [r, g, b, 0] }
        return VideoFrame(width: width, height: height, pixels: Data(bytes))
    }

    /// Renders at 10 output pixels per game pixel and returns BGRA bytes.
    private func render(_ renderer: ScreenRenderer, _ filter: ScreenFilter, _ platform: GamePlatform,
                        width: Int, height: Int, parts: [ScreenPart] = []) throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.pixelFormat, width: width * 10, height: height * 10, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        renderer.render(into: target, filter: filter, platform: platform, parts: parts)
        var out = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&out, bytesPerRow: target.width * 4,
                        from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return out
    }

    private func pixel(_ data: [UInt8], x: Int, y: Int, width: Int) -> (r: Int, g: Int, b: Int) {
        let i = (y * width + x) * 4
        return (Int(data[i + 2]), Int(data[i + 1]), Int(data[i]))
    }

    func testPlainScalingIsNearestNeighbourAndExact() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame([(255, 0, 0), (0, 0, 255)], width: 2, height: 1))
        let out = try render(renderer, .none, .gbc, width: 2, height: 1)
        for x in [0, 5, 9] { XCTAssertTrue(pixel(out, x: x, y: 5, width: 20) == (255, 0, 0)) }
        for x in [10, 15, 19] { XCTAssertTrue(pixel(out, x: x, y: 5, width: 20) == (0, 0, 255)) }
    }

    func testLCDGridDarkensPixelEdgesOnly() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        let white = frame([(200, 200, 200)], width: 1, height: 1)
        renderer.upload(white)
        renderer.upload(white)   // same picture twice, so the fade doesn't matter
        let out = try render(renderer, .lcdGrid, .gba, width: 1, height: 1)
        let centre = pixel(out, x: 5, y: 5, width: 10)
        let edge = pixel(out, x: 0, y: 0, width: 10)
        XCTAssertGreaterThan(centre.g, 180)
        XCTAssertLessThan(edge.g, centre.g - 30)
    }

    func testColourCorrectionMutesTheGBAsColours() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame([(255, 0, 0)], width: 1, height: 1))
        let c = pixel(try render(renderer, .colorCorrection, .gba, width: 1, height: 1), x: 5, y: 5, width: 10)
        XCTAssertLessThan(c.r, 255)
        XCTAssertGreaterThan(c.g, 0)   // red bleeds into green on the real screen
        XCTAssertGreaterThan(c.r, c.g * 2)
    }

    /// The screen effects are for the GB, GBC and GBA only: the SNES, DS and 3DS are drawn exactly as the game drew them.
    func testEffectsLeaveEveryOtherConsolePlain() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        let red = frame([(255, 0, 0)], width: 1, height: 1)
        renderer.upload(red)
        renderer.upload(red)
        for platform in GamePlatform.allCases where ![.gb, .gbc, .gba].contains(platform) {
            XCTAssertFalse(ScreenFilter.applies(to: platform), "\(platform)")
            for filter in ScreenFilter.allCases {
                let out = try render(renderer, filter, platform, width: 1, height: 1)
                for (x, y) in [(5, 5), (0, 0), (9, 9)] {
                    XCTAssertTrue(pixel(out, x: x, y: y, width: 10) == (255, 0, 0), "\(platform) \(filter) at \(x),\(y)")
                }
            }
        }
        for platform in [GamePlatform.gb, .gbc, .gba] {
            XCTAssertTrue(ScreenFilter.applies(to: platform), "\(platform)")
            // The LCD grid darkens the pixel edges on all three.
            let grid = try render(renderer, .lcdGrid, platform, width: 1, height: 1)
            XCTAssertFalse(pixel(grid, x: 0, y: 0, width: 10) == (255, 0, 0), "\(platform) grid")
        }
        // Colour correction changes the Color's and the GBA's colours, not the original Game Boy's shades.
        XCTAssertFalse(pixel(try render(renderer, .colorCorrection, .gbc, width: 1, height: 1), x: 5, y: 5, width: 10) == (255, 0, 0))
        XCTAssertTrue(pixel(try render(renderer, .colorCorrection, .gb, width: 1, height: 1), x: 5, y: 5, width: 10) == (255, 0, 0))
    }

    /// The DS skins draw the two screens apart: the top half of the frame into one
    /// place and the bottom half into another, with black between.
    func testPartsDrawEachHalfInItsOwnPlace() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        // 1 x 2 frame: red on top, blue below. Output 10 x 20: side by side, 4 wide each.
        renderer.upload(frame([(255, 0, 0), (0, 0, 255)], width: 1, height: 2))
        let parts = [ScreenPart(source: CGRect(x: 0, y: 0, width: 1, height: 0.5), frame: CGRect(x: 0, y: 0, width: 4, height: 20)),
                     ScreenPart(source: CGRect(x: 0, y: 0.5, width: 1, height: 0.5), frame: CGRect(x: 6, y: 0, width: 4, height: 20))]
        let out = try render(renderer, .none, .nds, width: 1, height: 2, parts: parts)
        for y in [0, 10, 19] {
            XCTAssertTrue(pixel(out, x: 1, y: y, width: 10) == (255, 0, 0), "top screen on the left at row \(y)")
            XCTAssertTrue(pixel(out, x: 5, y: y, width: 10) == (0, 0, 0), "black between at row \(y)")
            XCTAssertTrue(pixel(out, x: 8, y: y, width: 10) == (0, 0, 255), "touch screen on the right at row \(y)")
        }
    }

    // MARK: Each console's own display settings

    private func render(_ renderer: ScreenRenderer, options: DisplayOptions, _ platform: GamePlatform,
                        width: Int, height: Int, parts: [ScreenPart] = []) throws -> [UInt8] {
        let descriptor = MTLTextureDescriptor.texture2DDescriptor(
            pixelFormat: renderer.pixelFormat, width: width * 10, height: height * 10, mipmapped: false)
        descriptor.usage = [.renderTarget, .shaderRead]
        descriptor.storageMode = .shared
        let target = try XCTUnwrap(renderer.device.makeTexture(descriptor: descriptor))
        renderer.render(into: target, options: options, platform: platform, parts: parts)
        var out = [UInt8](repeating: 0, count: target.width * target.height * 4)
        target.getBytes(&out, bytesPerRow: target.width * 4,
                        from: MTLRegionMake2D(0, 0, target.width, target.height), mipmapLevel: 0)
        return out
    }

    func testSmoothScalingBlendsWhereSharpKeepsPixelsSquare() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame([(255, 0, 0), (0, 0, 255)], width: 2, height: 1))
        let sharp = try render(renderer, options: .plain, .snes, width: 2, height: 1)
        let smooth = try render(renderer, options: DisplayOptions(smooth: true), .snes, width: 2, height: 1)
        XCTAssertTrue(pixel(sharp, x: 9, y: 5, width: 20) == (255, 0, 0), "sharp: the red pixel stays red to its edge")
        let edge = pixel(smooth, x: 9, y: 5, width: 20)
        XCTAssertGreaterThan(edge.b, 60, "smooth: blue blended in at the edge")
        XCTAssertGreaterThan(edge.r, 60)
    }

    /// Smoothing the DS's two screens never blends one into the other.
    func testSmoothDSScreensDontBleedIntoEachOther() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame([(255, 0, 0), (0, 0, 255)], width: 1, height: 2))
        let parts = [ScreenPart(source: CGRect(x: 0, y: 0, width: 1, height: 0.5), frame: CGRect(x: 0, y: 0, width: 10, height: 10)),
                     ScreenPart(source: CGRect(x: 0, y: 0.5, width: 1, height: 0.5), frame: CGRect(x: 0, y: 10, width: 10, height: 10))]
        let out = try render(renderer, options: DisplayOptions(smooth: true), .nds, width: 1, height: 2, parts: parts)
        XCTAssertTrue(pixel(out, x: 5, y: 9, width: 10) == (255, 0, 0), "top screen's bottom row stays red")
        XCTAssertTrue(pixel(out, x: 5, y: 10, width: 10) == (0, 0, 255), "touch screen's top row stays blue")
    }

    func testScanlinesDarkenBetweenRows() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame([(200, 200, 200)], width: 1, height: 1))
        let out = try render(renderer, options: DisplayOptions(scanlines: true), .snes, width: 1, height: 1)
        let top = pixel(out, x: 5, y: 2, width: 10), low = pixel(out, x: 5, y: 8, width: 10)
        XCTAssertGreaterThan(top.g, 190, "the row itself is left bright")
        XCTAssertLessThan(low.g, top.g - 40, "the gap below it is dark")
    }

    func testCRTCurvesTheGlassAndShowsAPhosphorMask() throws {
        let renderer = try XCTUnwrap(ScreenRenderer())
        renderer.upload(frame(Array(repeating: (180, 180, 180), count: 16), width: 4, height: 4))
        let out = try render(renderer, options: DisplayOptions(crt: true), .snes, width: 4, height: 4)
        XCTAssertTrue(pixel(out, x: 0, y: 0, width: 40) == (0, 0, 0), "the curved glass leaves the corner black")
        // Middle of a row: neighbouring screen columns lean red, green and blue in turn.
        let row = 15
        let three = (18...20).map { pixel(out, x: $0, y: row, width: 40) }
        let leaders = three.map { p -> Int in p.r >= max(p.g, p.b) ? 0 : p.g >= p.b ? 1 : 2 }
        XCTAssertEqual(Set(leaders).count, 3, "a red, a green and a blue column: \(three)")
        // Between two rows it's darker than in the middle of one.
        let middle = pixel(out, x: 20, y: 15, width: 40), between = pixel(out, x: 20, y: 19, width: 40)
        XCTAssertLessThan(between.r + between.g + between.b, middle.r + middle.g + middle.b)
    }

    func testTVEffectForEveryConsoleAndTheOldSNESSwitch() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "tv-\(UUID().uuidString)"))
        defaults.set(true, forKey: DisplaySettings.snesScanlines)   // before 0.7.0
        XCTAssertEqual(DisplaySettings.tvEffect(for: .snes, defaults), .scanlines)
        defaults.set(TVEffect.crt.rawValue, forKey: DisplaySettings.tvEffectKey(.snes))
        XCTAssertEqual(DisplayOptions.current(for: .snes, defaults: defaults), DisplayOptions(crt: true))
        defaults.set(TVEffect.scanlines.rawValue, forKey: DisplaySettings.tvEffectKey(.gba))
        defaults.set(DisplayScaling.smooth.rawValue, forKey: DisplaySettings.gbScaling)
        for platform in [GamePlatform.gb, .gbc, .gba] {
            XCTAssertEqual(DisplayOptions.current(for: platform, defaults: defaults), DisplayOptions(scanlines: true, smooth: true), "\(platform)")
        }
        defaults.set(TVEffect.crt.rawValue, forKey: DisplaySettings.tvEffectKey(.n3ds))
        XCTAssertTrue(DisplayOptions.current(for: .n3ds, defaults: defaults).crt)
        XCTAssertFalse(DisplayOptions.current(for: .nds, defaults: defaults).crt, "each console its own")
        XCTAssertTrue(GameScreenEffect.choices(for: .nds).contains(.crt))
    }

    func testScreenSizePositionAndIntegerScaling() {
        let bounds = CGRect(x: 0, y: 0, width: 400, height: 600)
        let gb = CGSize(width: 160, height: 144)
        // Default: fills the width (snapped only when small pixels make it worthwhile).
        var fit = ScreenFit()
        let full = fit.frame(for: gb, in: bounds, displayScale: 3, snapSmall: false)
        XCTAssertEqual(full.width, 400, accuracy: 0.5)
        XCTAssertEqual(full.midY, 300, accuracy: 1)
        fit.size = 0.5
        XCTAssertEqual(fit.frame(for: gb, in: bounds, displayScale: 3, snapSmall: false).width, 200, accuracy: 0.5)
        fit.position = .top
        XCTAssertEqual(fit.frame(for: gb, in: bounds, displayScale: 3, snapSmall: false).minY, 0)
        fit.position = .bottom
        XCTAssertEqual(fit.frame(for: gb, in: bounds, displayScale: 3, snapSmall: false).maxY, 600, accuracy: 1)
        // Integer: 400 points x 3 = 1200 device pixels; 160 x 7 = 1120 fits, so each game pixel is 7.
        fit = ScreenFit(integer: true)
        let whole = fit.frame(for: gb, in: bounds, displayScale: 3, snapSmall: false)
        XCTAssertEqual(whole.width * 3, 1120, accuracy: 0.5)
        XCTAssertEqual(whole.midX, 200, accuracy: 1)
        // Too small for even one device pixel each: it fits instead.
        XCTAssertEqual(fit.frame(for: CGSize(width: 2000, height: 100), in: bounds, displayScale: 1, snapSmall: false).width, 400, accuracy: 0.5)

        let defaults = UserDefaults(suiteName: "fit-\(UUID().uuidString)")!
        XCTAssertEqual(ScreenFit.current(defaults), ScreenFit())
        defaults.set(0.1, forKey: ScreenFit.sizeKey)
        XCTAssertEqual(ScreenFit.current(defaults).size, 0.5, "never smaller than half")
    }

    /// Every console's settings read on their own, and the defaults leave each picture as it was.
    func testEachConsoleHasItsOwnDisplaySettings() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "display-\(UUID().uuidString)"))
        for platform in GamePlatform.allCases {
            XCTAssertEqual(DisplayOptions.current(for: platform, defaults: defaults), .plain, "\(platform) plain by default")
        }
        XCTAssertEqual(DisplaySettings.aspect(for: .snes, defaults: defaults), 8.0 / 7.0)
        XCTAssertEqual(DisplaySettings.resolution(defaults), 1)

        defaults.set(ScreenFilter.lcdGridAndColor.rawValue, forKey: ScreenFilter.key)
        defaults.set(true, forKey: DisplaySettings.snesScanlines)
        defaults.set(SNESAspect.tv.rawValue, forKey: DisplaySettings.snesAspect)
        defaults.set(true, forKey: DisplaySettings.ndsLCDGrid)
        defaults.set(DisplayScaling.smooth.rawValue, forKey: DisplaySettings.n3dsScaling)
        defaults.set(3, forKey: DisplaySettings.n3dsResolution)

        for platform in [GamePlatform.gb, .gbc, .gba] {
            let o = DisplayOptions.current(for: platform, defaults: defaults)
            XCTAssertTrue(o.lcdGrid && o.colorCorrection && !o.scanlines && !o.smooth, "\(platform)")
        }
        XCTAssertEqual(DisplayOptions.current(for: .snes, defaults: defaults), DisplayOptions(scanlines: true))
        XCTAssertEqual(DisplayOptions.current(for: .nds, defaults: defaults), DisplayOptions(lcdGrid: true))
        XCTAssertEqual(DisplayOptions.current(for: .n3ds, defaults: defaults), DisplayOptions(smooth: true))
        XCTAssertEqual(DisplaySettings.aspect(for: .snes, defaults: defaults), 4.0 / 3.0)
        XCTAssertEqual(DisplaySettings.aspect(for: .gba, defaults: defaults), 3.0 / 2.0, "4:3 is the SNES's alone")
        XCTAssertEqual(DisplaySettings.resolution(defaults), 3)
        defaults.set(7, forKey: DisplaySettings.n3dsResolution)
        XCTAssertEqual(DisplaySettings.resolution(defaults), 1, "an unknown resolution falls back to the console's")
    }
}
