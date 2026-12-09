// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import SwiftUI
@testable import PocketPlay

/// Every cover fills the same square tile, whatever its shape, so a DS box isn't drawn
/// smaller than a Game Boy one.
@MainActor
final class CoverArtTests: XCTestCase {
    private func solid(_ size: CGSize) -> UIImage {
        let format = UIGraphicsImageRendererFormat(); format.scale = 1; format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in
            UIColor.red.setFill(); UIRectFill(CGRect(origin: .zero, size: size))
        }
    }

    func testEveryShapeOfCoverFillsTheWholeTile() throws {
        // A tall DS-style box, a square cartridge box and a wide one.
        for size in [CGSize(width: 300, height: 340), CGSize(width: 300, height: 300), CGSize(width: 400, height: 280)] {
            let renderer = ImageRenderer(content: CoverArt(image: solid(size)).frame(width: 100))
            renderer.scale = 1
            let image = try XCTUnwrap(renderer.uiImage, "\(size)")
            XCTAssertEqual(image.size, CGSize(width: 100, height: 100), "\(size): a square tile")
            let cg = try XCTUnwrap(image.cgImage)
            let data = try XCTUnwrap(cg.dataProvider?.data as Data?)
            let bpr = cg.bytesPerRow, bpp = cg.bitsPerPixel / 8
            // Red right into each corner: no empty margin anywhere.
            for (x, y) in [(1, 1), (98, 1), (1, 98), (98, 98), (50, 1), (1, 50)] {
                let i = y * bpr + x * bpp
                let alpha = cg.alphaInfo == .none || cg.alphaInfo == .noneSkipLast || cg.alphaInfo == .noneSkipFirst ? 255 : Int(data[i + 3])
                XCTAssertGreaterThan(alpha, 200, "\(size): empty at \(x),\(y)")
            }
        }
    }
}
