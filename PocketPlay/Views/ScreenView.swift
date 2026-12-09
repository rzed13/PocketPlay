// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import Metal
import QuartzCore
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

    /// The effects are made for the handhelds' LCDs (GB, GBC, GBA); the SNES, DS and 3DS are drawn plain.
    static func applies(to platform: GamePlatform) -> Bool { [.gb, .gbc, .gba].contains(platform) }

    var lcdGrid: Bool { self == .lcdGrid || self == .lcdGridAndColor }
    var colorCorrection: Bool { self == .colorCorrection || self == .lcdGridAndColor }
}

/// Shows the emulator's frames with crisp, nearest-neighbour scaling at the
/// correct aspect ratio (10:9 for GB/GBC, 3:2 for GBA), drawn with Metal.
struct ScreenView: UIViewRepresentable {
    let session: EmulatorSession
    var platform: GamePlatform
    /// The DS skins show the two screens apart; empty shows the picture whole.
    var parts: [ScreenPart] = []
    /// False for the link cable's two screens: they stay on the device.
    var usesTV = true

    func makeUIView(context: Context) -> ScreenUIView {
        let view = ScreenUIView()
        view.platform = platform
        view.parts = parts
        guard usesTV else {
            session.onFrame = { [weak view] frame in view?.show(frame) }
            return view
        }
        view.followsTV = true
        // Each frame is drawn once: on the TV while one shows the game, otherwise here.
        session.onFrame = { [weak view] frame in
            if !TVOutput.shared.show(frame) { view?.show(frame) }
        }
        TVOutput.shared.beginGame(platform: platform)
        return view
    }

    func updateUIView(_ uiView: ScreenUIView, context: Context) {
        uiView.platform = platform
        uiView.parts = parts
        if usesTV { TVOutput.shared.beginGame(platform: platform) }
    }

    static func dismantleUIView(_ uiView: ScreenUIView, coordinator: ()) {
        if uiView.followsTV { TVOutput.shared.endGame() }
    }
}

/// One piece of the picture and where it goes: `source` in fractions of the
/// frame (top-left origin), `frame` in the screen view's points.
struct ScreenPart: Equatable {
    var source: CGRect
    var frame: CGRect
}

/// The game screen. Everything Metal does (building the shaders, uploading
/// frames, waiting for a drawable, drawing) happens on its own queue, so the
/// main thread never waits on the GPU or the display: a slow GPU drops frames
/// instead of freezing touches and animations.
final class ScreenUIView: UIView {
    var platform: GamePlatform = .gb {
        didSet {
            if oldValue != platform {
                options = .current(for: platform)
                pipe.set(options: options, platform: platform)
                setNeedsLayout()
            }
        }
    }
    private var imageSize = CGSize(width: 240, height: 160)
    private let metalLayer = CAMetalLayer()
    /// Used if Metal can't start or the GPU reports an error.
    private let fallbackLayer = CALayer()
    private let pipe: ScreenPipe
    private var usingFallback = false
    private var lastFrame: VideoFrame?
    private var options = DisplayOptions.current(for: .gb)
    private var settingsObserver: NSObjectProtocol?
    private var tvObserver: NSObjectProtocol?
    /// The phone's game screen: when the TV lets go of the game, it shows the newest frame.
    var followsTV = false
    /// Pieces of the picture drawn apart (the DS's two screens); empty draws it whole.
    var parts: [ScreenPart] = [] {
        didSet { if parts != oldValue { setNeedsLayout() } }
    }
    /// The fallback's pieces, when `parts` is set.
    private var partLayers: [CALayer] = []

    override init(frame: CGRect) {
        pipe = ScreenPipe(layer: metalLayer)
        super.init(frame: frame)
        backgroundColor = .black
        for sublayer in [fallbackLayer, metalLayer] as [CALayer] {
            sublayer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull()]
            layer.addSublayer(sublayer)
        }
        fallbackLayer.magnificationFilter = .nearest
        fallbackLayer.contentsGravity = .resize
        metalLayer.pixelFormat = ScreenRenderer.pixelFormat
        metalLayer.framebufferOnly = true
        metalLayer.isOpaque = true
        metalLayer.allowsNextDrawableTimeout = true
        metalLayer.device = ScreenPipe.device
        if ScreenPipe.device == nil {
            usingFallback = true
            metalLayer.isHidden = true
        }
        pipe.onFailure = { [weak self] in self?.useFallback() }
        pipe.set(options: options, platform: platform)
        isAccessibilityElement = true
        accessibilityLabel = "Game screen"
        // A display setting change shows straight away, even on a paused game.
        settingsObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: nil, queue: .main) { [weak self] _ in
            guard let self else { return }
            let now = DisplayOptions.current(for: self.platform)
            if now != self.options {
                self.options = now
                self.pipe.set(options: now, platform: self.platform)
            }
            if self.displayAspect != self.lastAspect || ScreenFit.current() != self.lastFit { self.setNeedsLayout() }
        }
        tvObserver = NotificationCenter.default.addObserver(
            forName: .tvOutputChanged, object: nil, queue: .main) { [weak self] _ in
            guard let self, self.followsTV, !TVOutput.shared.isPlayingOnTV,
                  let frame = TVOutput.shared.lastFrame else { return }
            self.show(frame)
        }
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) is not used") }

    deinit {
        if let tvObserver { NotificationCenter.default.removeObserver(tvObserver) }
        if let settingsObserver { NotificationCenter.default.removeObserver(settingsObserver) }
    }

    /// The SNES can be shown at 4:3, as a TV stretched it; every other picture keeps its pixels square.
    private var displayAspect: CGFloat? {
        platform == .snes && DisplaySettings.snesAspect() == .tv ? SNESAspect.tv.ratio : nil
    }
    private var lastAspect: CGFloat?
    private var lastFit: ScreenFit?

    func show(_ frame: VideoFrame) {
        lastFrame = frame
        let size = CGSize(width: frame.width, height: frame.height)
        if size != imageSize {
            imageSize = size
            setNeedsLayout()
        }
        if usingFallback {
            let image = frame.cgImage
            fallbackLayer.contents = image
            for layer in partLayers { layer.contents = image }
        } else {
            pipe.submit(frame)
        }
    }

    /// Switches to plain Core Animation drawing for the rest of this game.
    private func useFallback() {
        guard !usingFallback else { return }
        usingFallback = true
        metalLayer.isHidden = true
        fallbackLayer.contents = lastFrame?.cgImage
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        let displayScale = window?.screen.scale ?? traitCollection.displayScale
        if !parts.isEmpty {
            layoutParts(scale: displayScale)
            return
        }
        pipe.set(parts: [])
        for layer in partLayers { layer.isHidden = true }
        fallbackLayer.isHidden = false
        // Fill the screen window. When each game pixel is under 4 device pixels,
        // snap to a whole number so pixels stay even; above that the difference
        // can't be seen, and snapping would leave a black border.
        // A touch screen always fills its window, so a finger lands where the skin expects.
        lastAspect = displayAspect
        // A stretched picture's width follows its height; its pixels aren't square, so it isn't snapped.
        let shown = lastAspect.map { CGSize(width: imageSize.height * $0, height: imageSize.height) } ?? imageSize
        // Settings › Display › Screen sizes and places it; a touch screen keeps filling its window.
        let fit = platform.hasTouchScreen ? ScreenFit() : ScreenFit.current()
        lastFit = fit
        var used = fit
        if lastAspect != nil { used.integer = false }   // a stretched picture has no whole multiple
        let rect = used.frame(for: shown, in: bounds, displayScale: displayScale,
                              snapSmall: lastAspect == nil && !platform.hasTouchScreen)
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = rect
        metalLayer.contentsScale = displayScale
        fallbackLayer.frame = rect
        CATransaction.commit()
        let pixels = CGSize(width: (rect.width * displayScale).rounded(), height: (rect.height * displayScale).rounded())
        if pixels.width > 0, pixels.height > 0 {
            pipe.resize(to: pixels)
        }
    }

    /// Each piece fills its own frame; the drawable covers the whole view.
    private func layoutParts(scale: CGFloat) {
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        metalLayer.frame = bounds
        metalLayer.contentsScale = scale
        fallbackLayer.isHidden = true
        while partLayers.count < parts.count {
            let layer = CALayer()
            layer.magnificationFilter = .nearest
            layer.contentsGravity = .resize
            layer.actions = ["contents": NSNull(), "bounds": NSNull(), "position": NSNull(), "frame": NSNull(), "contentsRect": NSNull()]
            self.layer.addSublayer(layer)
            partLayers.append(layer)
        }
        for (i, layer) in partLayers.enumerated() {
            layer.isHidden = !usingFallback || i >= parts.count
            guard i < parts.count else { continue }
            layer.frame = parts[i].frame
            layer.contentsRect = parts[i].source
            layer.contents = lastFrame?.cgImage
        }
        CATransaction.commit()
        let pixels = CGSize(width: (bounds.width * scale).rounded(), height: (bounds.height * scale).rounded())
        pipe.set(parts: parts.map { ScreenPart(source: $0.source,
                                               frame: CGRect(x: $0.frame.minX * scale, y: $0.frame.minY * scale,
                                                             width: $0.frame.width * scale, height: $0.frame.height * scale)) })
        if pixels.width > 0, pixels.height > 0 {
            pipe.resize(to: pixels)
        }
    }
}

/// Owns the Metal work for one screen, on a private serial queue.
final class ScreenPipe {
    static let device = MTLCreateSystemDefaultDevice()

    private let queue = DispatchQueue(label: "PocketPlay.screen", qos: .userInteractive)
    private let layer: CAMetalLayer
    /// Called on the main thread if Metal can't draw.
    var onFailure: (() -> Void)?

    // Shared with the main thread, under `lock`.
    private let lock = NSLock()
    private var pendingFrame: VideoFrame?
    private var options = DisplayOptions.plain
    private var platform = GamePlatform.gb
    private var drawableSize = CGSize.zero
    /// In drawable pixels; empty draws the frame over the whole drawable.
    private var parts: [ScreenPart] = []
    private var scheduled = false

    // Queue only.
    private var renderer: ScreenRenderer?
    private var failed = false
    private var inFlight = 0
    private var skippedWhileBusy = false

    init(layer: CAMetalLayer) {
        self.layer = layer
    }

    func submit(_ frame: VideoFrame) {
        lock.lock(); pendingFrame = frame; lock.unlock()
        schedule()
    }

    func set(options: DisplayOptions, platform: GamePlatform) {
        lock.lock(); self.options = options; self.platform = platform; lock.unlock()
        schedule()
    }

    func set(parts: [ScreenPart]) {
        lock.lock()
        let changed = parts != self.parts
        self.parts = parts
        lock.unlock()
        if changed { schedule() }
    }

    func resize(to size: CGSize) {
        lock.lock(); drawableSize = size; lock.unlock()
        schedule()
    }

    /// Runs one draw on the queue, coalescing requests that arrive meanwhile.
    private func schedule() {
        lock.lock()
        let already = scheduled
        scheduled = true
        lock.unlock()
        if !already { queue.async { [weak self] in self?.run() } }
    }

    private func run() {
        lock.lock()
        scheduled = false
        let frame = pendingFrame
        pendingFrame = nil
        let options = self.options, platform = self.platform, size = drawableSize, parts = self.parts
        lock.unlock()

        guard !failed else { return }
        if renderer == nil {
            renderer = ScreenRenderer()
            if renderer == nil { return fail() }
        }
        guard let renderer else { return }
        if let frame { renderer.upload(frame) }
        guard renderer.hasFrame, size.width > 0, size.height > 0 else { return }
        // Keep at most two frames on the GPU; drop one rather than wait.
        guard inFlight < 2 else { skippedWhileBusy = true; return }
        if layer.drawableSize != size { layer.drawableSize = size }
        guard let drawable = layer.nextDrawable() else { return }
        inFlight += 1
        renderer.draw(to: drawable, options: options, platform: platform, parts: parts) { [weak self] ok in
            self?.queue.async {
                guard let self else { return }
                self.inFlight -= 1
                if !ok {
                    self.fail()
                } else if self.skippedWhileBusy {
                    self.skippedWhileBusy = false
                    self.schedule()
                }
            }
        }
    }

    private func fail() {
        failed = true
        DispatchQueue.main.async { [weak self] in self?.onFailure?() }
    }
}

/// Uploads frames into textures and draws them through ScreenShaders.metal.
/// Use from one thread at a time.
final class ScreenRenderer {
    static let pixelFormat = MTLPixelFormat.bgra8Unorm
    let device: MTLDevice
    var pixelFormat: MTLPixelFormat { Self.pixelFormat }
    private let queue: MTLCommandQueue
    private let pipeline: MTLRenderPipelineState
    /// The newest frame and the one before it (for the LCD's slow response).
    private var current: MTLTexture?
    private var previous: MTLTexture?
    /// Every texture made for the current frame size, reused once the GPU is done with it.
    private var pool: [MTLTexture] = []
    /// How many unfinished GPU draws read each texture. Completion handlers
    /// run on Metal's own thread, so it's kept under `busyLock`.
    private var busy: [ObjectIdentifier: Int] = [:]
    private let busyLock = NSLock()

    var hasFrame: Bool { current != nil }

    /// Matches ScreenParams in ScreenShaders.metal.
    private struct Params {
        var sourceSize: SIMD2<Float>
        var outputSize: SIMD2<Float>
        var lcdGrid: Int32
        var correction: Int32
        var ghosting: Float
        var smooth: Int32 = 0
        var scanlines: Int32 = 0
        var crt: Float = 0
        var pad1 = SIMD2<Float>(0, 0)
        var uvRect = SIMD4<Float>(0, 0, 1, 1)
    }

    init?() {
        guard let device = ScreenPipe.device,
              let queue = device.makeCommandQueue(),
              let library = device.makeDefaultLibrary() else { return nil }
        let descriptor = MTLRenderPipelineDescriptor()
        descriptor.vertexFunction = library.makeFunction(name: "screen_vertex")
        descriptor.fragmentFunction = library.makeFunction(name: "screen_fragment")
        descriptor.colorAttachments[0].pixelFormat = Self.pixelFormat
        guard let pipeline = try? device.makeRenderPipelineState(descriptor: descriptor) else { return nil }
        self.device = device
        self.queue = queue
        self.pipeline = pipeline
    }

    func upload(_ frame: VideoFrame) {
        guard frame.buffer.count >= frame.bytesPerRow * frame.height else { return }
        // A new size (another game, or the GB boot logo giving way) starts a new pool.
        if let first = pool.first, first.width != frame.width || first.height != frame.height {
            pool.removeAll()
        }
        // Never write into the newest frame or one the GPU is still reading:
        // that could show half of one frame and half of the next.
        busyLock.lock()
        var texture = pool.first { $0 !== current && (busy[ObjectIdentifier($0)] ?? 0) == 0 }
        busyLock.unlock()
        if texture == nil {
            let descriptor = MTLTextureDescriptor.texture2DDescriptor(
                pixelFormat: .rgba8Unorm, width: frame.width, height: frame.height, mipmapped: false)
            descriptor.usage = .shaderRead
            texture = device.makeTexture(descriptor: descriptor)
            if let texture { pool.append(texture) }
        }
        guard let texture else { return }
        frame.withUnsafeBytes { bytes in
            texture.replace(region: MTLRegionMake2D(0, 0, frame.width, frame.height), mipmapLevel: 0,
                            withBytes: bytes.baseAddress!, bytesPerRow: frame.bytesPerRow)
        }
        previous = current?.width == frame.width && current?.height == frame.height ? current : texture
        current = texture
    }

    /// Draws into a layer's drawable and presents it. `completion` gets false on a GPU error.
    func draw(to drawable: CAMetalDrawable, options: DisplayOptions, platform: GamePlatform, parts: [ScreenPart] = [],
              completion: @escaping (Bool) -> Void) {
        guard let commands = queue.makeCommandBuffer() else { return completion(true) }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = drawable.texture
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].clearColor = MTLClearColor(red: 0, green: 0, blue: 0, alpha: 1)
        pass.colorAttachments[0].storeAction = .store
        encode(into: commands, pass: pass,
               outputSize: CGSize(width: drawable.texture.width, height: drawable.texture.height),
               options: options, platform: platform, parts: parts)
        commands.present(drawable)
        commands.addCompletedHandler { buffer in completion(buffer.status != .error) }
        commands.commit()
    }

    /// Draws the latest frame into any texture (used by the tests).
    func render(into target: MTLTexture, filter: ScreenFilter, platform: GamePlatform, parts: [ScreenPart] = []) {
        render(into: target, options: DisplayOptions(filter: filter, platform: platform), platform: platform, parts: parts)
    }

    func render(into target: MTLTexture, options: DisplayOptions, platform: GamePlatform, parts: [ScreenPart] = []) {
        guard let commands = queue.makeCommandBuffer() else { return }
        let pass = MTLRenderPassDescriptor()
        pass.colorAttachments[0].texture = target
        pass.colorAttachments[0].loadAction = .clear
        pass.colorAttachments[0].storeAction = .store
        encode(into: commands, pass: pass, outputSize: CGSize(width: target.width, height: target.height),
               options: options, platform: platform, parts: parts)
        commands.commit()
        commands.waitUntilCompleted()
    }

    private func encode(into commands: MTLCommandBuffer, pass: MTLRenderPassDescriptor, outputSize: CGSize,
                        options: DisplayOptions, platform: GamePlatform, parts: [ScreenPart] = []) {
        guard let current, let encoder = commands.makeRenderCommandEncoder(descriptor: pass) else { return }
        let correction: Int32
        switch platform {
        case .gbc: correction = 1
        case .gba: correction = 2
        default: correction = 0      // the original Game Boy's shades are left as they are
        }
        var params = Params(
            sourceSize: SIMD2(Float(current.width), Float(current.height)),
            outputSize: SIMD2(Float(outputSize.width), Float(outputSize.height)),
            lcdGrid: options.lcdGrid ? 1 : 0,
            correction: options.colorCorrection ? correction : 0,
            ghosting: options.ghosting ? 0.25 : 0,
            smooth: options.smooth ? 1 : 0,
            scanlines: options.scanlines ? 1 : 0,
            crt: options.crt ? 1 : 0)
        // Marked busy until this draw finishes, so `upload` leaves them alone.
        let used = [current, previous ?? current].map(ObjectIdentifier.init)
        busyLock.lock()
        for id in used { busy[id, default: 0] += 1 }
        busyLock.unlock()
        commands.addCompletedHandler { [weak self] _ in
            guard let self else { return }
            self.busyLock.lock()
            for id in used {
                let left = (self.busy[id] ?? 1) - 1
                self.busy[id] = left > 0 ? left : nil
            }
            self.busyLock.unlock()
        }
        encoder.setRenderPipelineState(pipeline)
        encoder.setFragmentTexture(current, index: 0)
        encoder.setFragmentTexture(previous ?? current, index: 1)
        if parts.isEmpty {
            encoder.setFragmentBytes(&params, length: MemoryLayout<Params>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        // Each piece of the picture in its own place: the viewport puts it there, and
        // the grid is worked out as if the whole frame were drawn at that scale.
        let target = CGRect(origin: .zero, size: outputSize)
        for part in parts {
            let frame = part.frame.intersection(target)
            guard !frame.isNull, frame.width >= 1, frame.height >= 1,
                  part.source.width > 0, part.source.height > 0 else { continue }
            encoder.setViewport(MTLViewport(originX: Double(frame.minX), originY: Double(frame.minY),
                                            width: Double(frame.width), height: Double(frame.height), znear: 0, zfar: 1))
            var piece = params
            piece.outputSize = SIMD2(Float(part.frame.width / part.source.width), Float(part.frame.height / part.source.height))
            piece.uvRect = SIMD4(Float(part.source.minX), Float(part.source.minY),
                                 Float(part.source.width), Float(part.source.height))
            encoder.setFragmentBytes(&piece, length: MemoryLayout<Params>.stride, index: 0)
            encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 4)
        }
        encoder.endEncoding()
    }
}
