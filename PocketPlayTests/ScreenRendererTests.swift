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
}
