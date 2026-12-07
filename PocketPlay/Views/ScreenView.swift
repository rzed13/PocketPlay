// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import SwiftUI
import UIKit

/// Shows the emulator's frames with crisp, nearest-neighbour scaling at the
/// correct aspect ratio (10:9 for GB/GBC, 3:2 for GBA).
struct ScreenView: UIViewRepresentable {
    let session: EmulatorSession

    func makeUIView(context: Context) -> ScreenUIView {
        let view = ScreenUIView()
        session.onFrame = { [weak view] image in view?.show(image) }
        return view
    }

    func updateUIView(_ uiView: ScreenUIView, context: Context) {}
}

final class ScreenUIView: UIView {
    private let screenLayer = CALayer()
    private var imageSize = CGSize(width: 240, height: 160)

    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = .black
        screenLayer.magnificationFilter = .nearest
        screenLayer.minificationFilter = .linear
        screenLayer.contentsGravity = .resize
        // Frames arrive 60 times a second; skip implicit animations.
        screenLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
        layer.addSublayer(screenLayer)
        isAccessibilityElement = true
        accessibilityLabel = "Game screen"
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    func show(_ image: CGImage) {
        let size = CGSize(width: image.width, height: image.height)
        if size != imageSize {
            imageSize = size
            setNeedsLayout()
        }
        screenLayer.contents = image
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // Fill the screen window. When each game pixel is under 4 device pixels,
        // snap to a whole number so pixels stay even; above that the difference
        // can't be seen, and snapping would leave a black border.
        let fitScale = min(bounds.width / imageSize.width, bounds.height / imageSize.height)
        let devicePixels = fitScale * traitCollection.displayScale
        let integerScale = floor(devicePixels) / traitCollection.displayScale
        let scale = devicePixels < 4 && integerScale >= 1 && integerScale / fitScale > 0.85 ? integerScale : fitScale
        let size = CGSize(width: imageSize.width * scale, height: imageSize.height * scale)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        screenLayer.frame = CGRect(x: (bounds.width - size.width) / 2,
                                   y: (bounds.height - size.height) / 2,
                                   width: size.width, height: size.height)
        CATransaction.commit()
    }
}
