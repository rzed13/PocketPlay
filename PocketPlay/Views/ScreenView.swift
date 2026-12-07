// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import MetalKit
import SwiftUI
import UIKit

/// Settings › Display: optional effects drawn over the game screen.
enum ScreenFilter: String, CaseIterable, Identifiable {
    case none
    case lcdGrid
    case colorCorrection
    case lcdGridAndColor

    static let key = "display.filter"
    static var current: ScreenFilter {
        UserDefaults.standard.string(forKey: key).flatMap(ScreenFilter.init(rawValue:)) ?? .none
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .none: return "None"
        case .lcdGrid: return "LCD Grid"
        case .colorCorrection: return "Colour Correction"
        case .lcdGridAndColor: return "LCD Grid + Colour"
        }
    }

    var lcdGrid: Bool { self == .lcdGrid || self == .lcdGridAndColor }
    var colorCorrection: Bool { self == .colorCorrection || self == .lcdGridAndColor }
}

/// Shows the emulator's frames with crisp, nearest-neighbour scaling at the
/// correct aspect ratio (10:9 for GB/GBC, 3:2 for GBA), drawn with Metal.
struct ScreenView: UIViewRepresentable {
    let session: EmulatorSession
    var platform: GamePlatform

    func makeUIView(context: Context) -> ScreenUIView {
        let view = ScreenUIView()
        view.platform = platform
        session.onFrame = { [weak view] frame in view?.show(frame) }
        return view
    }

    func updateUIView(_ uiView: ScreenUIView, context: Context) {
        uiView.platform = platform
    }
}

final class ScreenUIView: UIView {
    var platform: GamePlatform = .gb {
        didSet { if oldValue != platform { redraw() } }
    }
    private var imageSize = CGSize(width: 240, height: 160)
    private let renderer = ScreenRenderer()
    private let metalView: MTKView
    /// Used only if Metal can't start.
    private let fallbackLayer = CALayer()
    private var defaultsObserver: NSObjectProtocol?

    override init(frame: CGRect) {
        metalView = MTKView(frame: .zero, device: renderer?.device)
        super.init(frame: frame)
        backgroundColor = .black
        if let renderer {
            metalView.colorPixelFormat = renderer.pixelFormat
            metalView.framebufferOnly = true
            // Draw only when a frame arrives (or a setting changes), not on a timer.
            metalView.isPaused = true
            metalView.enableSetNeedsDisplay = false
            metalView.autoResizeDrawable = true
            metalView.isOpaque = true
            metalView.backgroundColor = .black
            metalView.isUserInteractionEnabled = false
            addSubview(metalView)
        } else {
            fallbackLayer.magnificationFilter = .nearest
            fallbackLayer.contentsGravity = .resize
            fallbackLayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull()]
            layer.addSublayer(fallbackLayer)
        }
        isAccessibilityElement = true
        accessibilityLabel = "Game screen"
        // A filter change shows straight away, even on a paused game.
        defaultsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            self?.redraw()
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let defaultsObserver { NotificationCenter.default.removeObserver(defaultsObserver) }
    }

    func show(_ frame: VideoFrame) {
        let size = CGSize(width: frame.width, height: frame.height)
        if size != imageSize {
            imageSize = size
            setNeedsLayout()
            layoutIfNeeded()
        }
        if let renderer {
            renderer.upload(frame)
            redraw()
        } else {
            fallbackLayer.contents = frame.cgImage
        }
    }

    private func redraw() {
        guard let renderer, metalView.bounds.width > 0 else { return }
        renderer.draw(in: metalView, filter: .current, platform: platform)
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
        let rect = CGRect(x: (bounds.width - size.width) / 2, y: (bounds.height - size.height) / 2,
                          width: size.width, height: size.height)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalView.frame = rect
        fallbackLayer.frame = rect
        CATransaction.commit()
        redraw()
    }
}

/// Uploads frames into textures and draws them through ScreenShaders.metal.
final class ScreenRenderer {
    let device: MTLDevice
    let pixelFormat = MTLPixelFormat.bgra8Unorm
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// The newest frame and the one before it (for the LCD's slow response).
    private var current: MTLTexture?
    private var previous: MTLTexture?

    /// Matches ScreenParams in ScreenShaders.metal.
    private struct Params {
        var sourceSize: SIMD2<Float>
        var outputSize: SIMD2<Float>
        var lcdGrid: Int32
        var correction: Int32
        var ghosting: Float
        var padding: Float = 0
    }

    init?() {
        guard let device = MTLCreateSystemDefaultDevice(),
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "screen_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "screen_fragment")
        descriptor.colorAttachments[0].pixelFormat = pixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func upload(_ frame: VideoFrame) {
        // Write into the older of the two textures (never the one on screen).
        var texture = previous !== current ? previous : nil
        if texture?.width != frame.width || texture?.height != frame.height {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: frame.width, height: frame.height, mipmapped: false)
            descriptor.usage = .shaderRead
            texture = device.makeTexture(descriptor: descriptor)
        }
        guard let texture else { return }
        frame.pixels.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: frame.bytesPerRow)
        }
        previous = current?.width == frame.width && current?.height == frame.height ? current : texture
        current = texture
    }

    func draw(in view: MTKView, filter: ScreenFilter, platform: GamePlatform) {
        guard current != nil, let drawable = view.currentDrawable,
              let pass = view.currentRenderPassDescriptor,
              let commands = queue.makeCommandBuffer() else { return }
        encode(into: commands, pass: pass, outputSize: view.drawableSize, filter: filter, platform: platform)
        commands.present(drawable)
        commands.commit()
    }

    /// Draws the latest frame into any texture (used by the tests).
    func render(into target: MTLTexture, filter: ScreenFilter, platform: GamePlatform) {
        guard let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        encode(into: commands, pass: pass, outputSize: CGSize(width: target.width, height: target.height),
               filter: filter, platform: platform)
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func encode(into commands: MTLCommandBuffer, pass: MTLRenderPassDescriptor, outputSize: CGSize,
                        filter: ScreenFilter, platform: GamePlatform) {
        guard let current, let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let correction: Int32
        switch platform {
        case .gb: correction = 0      // original Game Boy shades are left as they are
        case .gbc: correction = 1
        case .gba: correction = 2
        }
        var params = Params(
            sourceSize: SIMD2(Float(current.width), Float(current.height)),
            outputSize: SIMD2(Float(outputSize.width), Float(outputSize.height)),
            lcdGrid: filter.lcdGrid ? 1 : 0,
            correction: filter.colorCorrection ? correction : 0,
            ghosting: filter.lcdGrid ? 0.25 : 0)
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(current, index: 0)
        encoder.setFragmentTexture(previous ?? current, index: 1)
        encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        encoder.endEncoding()
    }
}
