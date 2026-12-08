// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// Memory for one frame's pixels. The emulator reuses a buffer once nothing
/// else (a frame on screen, an image made from it) holds it any more.
final class PixelBuffer {
    let count: Int
    let bytes: UnsafeMutableRawPointer

    init(count: Int) {
        self.count = count
        bytes = .allocate(byteCount: max(count, 1), alignment: 16)
    }

    deinit { bytes.deallocate() }
}

/// One finished frame: tightly packed 32-bit pixels, R,G,B,X bytes in memory.
struct VideoFrame {
    let width: Int
    let height: Int
    let buffer: PixelBuffer

    var bytesPerRow: Int { width * 4 }

    init(width: Int, height: Int, buffer: PixelBuffer) {
        self.width = width
        self.height = height
        self.buffer = buffer
    }

    /// A frame holding a copy of `pixels`.
    init(width: Int, height: Int, pixels: Data) {
        let buffer = PixelBuffer(count: pixels.count)
        pixels.withUnsafeBytes { buffer.bytes.copyMemory(from: $0.baseAddress!, byteCount: pixels.count) }
        self.init(width: width, height: height, buffer: buffer)
    }

    func withUnsafeBytes<R>(_ body: (UnsafeRawBufferPointer) throws -> R) rethrows -> R {
        try body(UnsafeRawBufferPointer(start: buffer.bytes, count: buffer.count))
    }

    /// The raw frame as an image (no display shaders), for screenshots and thumbnails.
    /// The image keeps the buffer, so it's never reused while the image is alive.
    var cgImage: CGImage? {
        let info = Unmanaged.passRetained(buffer).toOpaque()
        guard let provider = CGDataProvider(dataInfo: info, data: buffer.bytes, size: buffer.count,
                                            releaseData: { info, _, _ in
                                                if let info { Unmanaged<PixelBuffer>.fromOpaque(info).release() }
                                            }) else {
            Unmanaged<PixelBuffer>.fromOpaque(info).release()
            return nil
        }
        return CGImage(width: width, height: height, bitsPerComponent: 8, bitsPerPixel: 32,
                       bytesPerRow: bytesPerRow, space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipLast.rawValue),
                       provider: provider, decode: nil, shouldInterpolate: false, intent: .defaultIntent)
    }
}
