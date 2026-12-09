// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import XCTest
import UIKit
@testable import PocketPlay

/// The DS and 3DS screens' frames: drawn whole, corners included, in every layout.
final class DSBezelTests: XCTestCase {
    static let shapes: [(String, CGSize, UIEdgeInsets)] = [
        ("phone portrait", CGSize(width: 402, height: 874), UIEdgeInsets(top: 62, left: 0, bottom: 34, right: 0)),
        ("phone landscape", CGSize(width: 874, height: 402), UIEdgeInsets(top: 0, left: 62, bottom: 21, right: 62)),
        ("SE portrait", CGSize(width: 375, height: 667), .zero),
        ("closed portrait", PreviewShape.foldableClosed.size, PreviewShape.foldableClosed.insets),
        ("closed landscape", PreviewShape.foldableClosedLandscape.size, PreviewShape.foldableClosedLandscape.insets),
        ("open portrait", PreviewShape.foldableOpen.size, PreviewShape.foldableOpen.insets),
        ("open landscape", PreviewShape.foldableOpenLandscape.size, PreviewShape.foldableOpenLandscape.insets),
    ]

    /// Renders the skin over a pure red picture and returns the colour at a point.
    @MainActor func render(_ layout: SkinLayout, _ platform: GamePlatform) -> UIImage {
        let skin = SkinPreview.render(layout: layout, style: SkinStyle(platform: platform, color: .classic),
                                      size: layout.size, scale: 2)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        return UIGraphicsImageRenderer(size: layout.size, format: format).image { _ in
            UIColor.red.setFill()
            UIRectFill(CGRect(origin: .zero, size: layout.size))
            skin.draw(at: .zero)
        }
    }

    func pixel(_ image: UIImage, _ point: CGPoint) -> (r: CGFloat, g: CGFloat, b: CGFloat) {
        guard let cg = image.cgImage else { return (0, 0, 0) }
        let x = Int(point.x * image.scale), y = Int(point.y * image.scale)
        var data = [UInt8](repeating: 0, count: 4)
        let ctx = CGContext(data: &data, width: 1, height: 1, bitsPerComponent: 8, bytesPerRow: 4,
                            space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        ctx.draw(cg, in: CGRect(x: -x, y: y - cg.height + 1, width: cg.width, height: cg.height))
        return (CGFloat(data[0]) / 255, CGFloat(data[1]) / 255, CGFloat(data[2]) / 255)
    }

    /// Just outside each corner of each screen, diagonally, the frame is drawn (not the
    /// game's red showing through), and the frame's corner lies
    /// wholly on the display.
    @MainActor func testScreenFramesAreWholeAtTheCorners() throws {
        let out = ProcessInfo.processInfo.environment["PP_BEZEL_OUT"].map { URL(fileURLWithPath: $0) }
        for platform in [GamePlatform.nds, .n3ds] {
            for (name, size, insets) in Self.shapes {
                for full in [false, true] where !full || size.width > size.height {
                    let layout = SkinLayout(size: size, insets: insets, platform: platform, fullScreen: full)
                    guard layout.dsLook != .none else { continue }
                    let image = render(layout, platform)
                    if let out { try image.pngData()?.write(to: out.appendingPathComponent("\(platform)-\(name)-\(full).png")) }
                    for (screen, frame) in [(layout.upperScreen, layout.upperBezel), (layout.lowerScreen, layout.lowerBezel)]
                    where !screen.isEmpty && !frame.isEmpty {
                        XCTAssertTrue(layout.bounds.contains(frame), "\(platform) \(name): frame \(frame) off the display")
                        let border = min(screen.minX - frame.minX, screen.minY - frame.minY)
                        let d = max(border * 0.5, 1)
                        for corner in [CGPoint(x: screen.minX - d, y: screen.minY - d), CGPoint(x: screen.maxX + d, y: screen.minY - d),
                                       CGPoint(x: screen.minX - d, y: screen.maxY + d), CGPoint(x: screen.maxX + d, y: screen.maxY + d)] {
                            // The frame is there: not the game showing through, nor cut off by the edge.
                            let c = pixel(image, corner)
                            XCTAssertFalse(c.r > 0.8 && c.g < 0.2 && c.b < 0.2,
                                           "\(platform) \(name) full=\(full): frame missing at \(corner)")
                            XCTAssertTrue(layout.bounds.contains(corner), "\(platform) \(name): frame corner off the display")
                        }
                    }
                }
            }
        }
    }
}
