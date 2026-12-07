// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import CoreGraphics
import Foundation

/// One finished frame: tightly packed 32-bit pixels, R,G,B,X bytes in memory.
struct VideoFrame {
    let width: Int
    let height: Int
    let pixels: Data

    var bytesPerRow: Int { width * 4 }

    /// The raw frame as an image (no display shaders), for screenshots and thumbnails.
    var cgImage: CGImage? {
        guard let provider = CGDataProvider(data: pixels as CFData) else { return nil }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
