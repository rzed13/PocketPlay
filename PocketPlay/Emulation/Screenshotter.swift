// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Photos
import UIKit

/// Saves the game screen alone (no skin or bezel), enlarged with hard pixel
/// edges, to Photos and to Documents/Screenshots so it also shows in Files.
enum Screenshotter {
    static var scale: Int { ScreenshotSetting.scale }

    static var folder: URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Screenshots", isDirectory: true)
    }

    static func capture(session: EmulatorSession, title: String, completion: @escaping (String) -> Void) {
        session.perform { [weak session] _ in
            guard let frame = session?.makeImage(), let png = enlarged(frame)?.pngData() else {
                DispatchQueue.main.async { completion("Couldn't take a screenshot") }
                return
            }
            DispatchQueue.main.async { store(png, title: title, completion: completion) }
        }
    }

    private static func enlarged(_ frame: CGImage) -> UIImage? {
        let size = CGSize(width: frame.width * scale, height: frame.height * scale)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            ctx.cgContext.interpolationQuality = .none
            // UIKit's context is flipped relative to CGImage drawing.
            ctx.cgContext.translateBy(x: 0, y: size.height)
            ctx.cgContext.scaleBy(x: 1, y: -1)
            ctx.cgContext.draw(frame, in: CGRect(origin: .zero, size: size))
        }
    }

    private static func store(_ png: Data, title: String, completion: @escaping (String) -> Void) {
        // Files app copy.
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd 'at' HH.mm.ss"
        let safeTitle = title.replacingOccurrences(of: "/", with: "-")
        let fm = FileManager.default
        try? fm.createDirectory(at: folder, withIntermediateDirectories: true)
        let fileURL = folder.appendingPathComponent("\(safeTitle) \(formatter.string(from: Date())).png")
        let savedToFiles = (try? png.write(to: fileURL)) != nil

        // Photos copy, asking only for permission to add.
        PHPhotoLibrary.requestAuthorization(for: .addOnly) { status in
            guard status == .authorized || status == .limited else {
                DispatchQueue.main.async {
                    completion(savedToFiles ? "Saved to Files (Photos access is off)" : "Couldn't save the screenshot")
                }
                return
            }
            PHPhotoLibrary.shared().performChanges({
                PHAssetCreationRequest.forAsset().addResource(with: .photo, data: png, options: nil)
            }) { ok, _ in
                DispatchQueue.main.async {
                    completion(ok ? "Screenshot saved to Photos" : (savedToFiles ? "Saved to Files" : "Couldn't save the screenshot"))
                }
            }
        }
    }
}
