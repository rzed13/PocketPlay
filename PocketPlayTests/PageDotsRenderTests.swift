// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import XCTest
@testable import PocketPlay

/// The page dots drawn at their real size, light and dark: each console's mark
/// has its details (screens, d-pad, buttons) and differs from every other.
@MainActor
final class PageDotsRenderTests: XCTestCase {
    private func image(_ page: LibraryPage, selected: Bool, dark: Bool) throws -> CGImage {
        let pages: [LibraryPage] = [page]
        let view = LibraryPageDots(pages: pages, selection: .constant(selected ? page : .favorites))
            .environment(\.colorScheme, dark ? .dark : .light)
            .padding(4)
            .background(dark ? Color.black : Color.white)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 3
        return try XCTUnwrap(renderer.cgImage)
    }

    private func pixels(_ image: CGImage) -> [UInt8] {
        var data = [UInt8](repeating: 0, count: image.width * image.height * 4)
        let context = CGContext(data: &data, width: image.width, height: image.height, bitsPerComponent: 8,
                                bytesPerRow: image.width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)!
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        return data
    }

    func testEveryConsoleMarkIsDistinctInLightAndDark() throws {
        let consoles = GamePlatform.allCases.map(LibraryPage.console)
        for dark in [false, true] {
            for selected in [false, true] {
                var seen: [[UInt8]] = []
                for page in consoles {
                    let shot = try image(page, selected: selected, dark: dark)
                    let data = pixels(shot)
                    XCTAssertFalse(seen.contains(data), "\(page) looks like another console (dark \(dark), selected \(selected))")
                    seen.append(data)
                    if let folder = ProcessInfo.processInfo.environment["DOT_SHOTS"] {
                        let name = "\(page.rawValue)-\(dark ? "dark" : "light")-\(selected ? "on" : "off").png"
                        try UIImage(cgImage: shot).pngData()?.write(to: URL(fileURLWithPath: folder).appendingPathComponent(name))
                    }
                }
            }
        }
    }
}
