// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// "Pause DS Games When Closed" (on unless turned off): folding the foldable shut during
/// a DS or 3DS game works like closing the console's lid. The game sleeps and the cover
/// screen shows the closed case; opening it again carries on. Off, the game keeps running
/// on the cover screen's own skin.
enum DuoLidSetting {
    static let key = "pauseDSWhenDuoClosed"

    static var pauses: Bool { UserDefaults.standard.object(forKey: key) as? Bool ?? true }

    /// Only the foldable has a lid to close (open or folded, either way up; not iPads).
    @MainActor static var applies: Bool {
        let device = PreviewDevice.current
        return device.isFoldable && device.portrait.size.width < 700
    }
}

struct DuoLid {
    /// True when the game is on the folded foldable's cover screen.
    static func isShut(size: CGSize, insets: UIEdgeInsets) -> Bool {
        SkinLayout.coverCamera(size: size, insets: insets) != nil
    }

    /// Whether a game on this display should be asleep: a two-screen game, the lid shut,
    /// and pausing on closing chosen.
    static func sleeps(platform: GamePlatform, size: CGSize, insets: UIEdgeInsets, pauses: Bool) -> Bool {
        (platform == .nds || platform == .n3ds) && pauses && isShut(size: size, insets: insets)
    }

    private(set) var pausedByLid = false

    /// The lid shut. True when the game should pause now (not if the player had paused it).
    mutating func shut(paused: Bool, editing: Bool) -> Bool {
        guard !paused, !editing else { return false }
        pausedByLid = true
        return true
    }

    /// The lid opened. True when the game should resume (only if shutting it paused it,
    /// and the pause menu hasn't been opened since).
    mutating func opened(menuOpen: Bool, editing: Bool) -> Bool {
        defer { pausedByLid = false }
        return pausedByLid && !menuOpen && !editing
    }
}

// MARK: The closed case

/// The closed case, filling the cover screen edge to edge: always sideways to the phone's
/// hinge, its own hinge bar along the screen edge by the phone's hinge, its raised panel
/// below that and the power and charge lights at the hinge bar's right end. Worked out in
/// a frame turned so the hinge is on top (`canvas`); `edge` says where that top is on screen.
struct ClosedLidLayout {
    enum Edge: Equatable { case top, bottom, left, right }

    /// The cover screen edge by the phone's hinge: the edge across from the camera hole.
    /// On the real phone the cover camera sits at the outer edge, away from the hinge (as on
    /// any flip phone), and iOS reports the hole's side as an inset. So with the inset on the
    /// left the hinge is on the right; sideways, inset on the left means the hinge is at the
    /// bottom. (0.6.2–0.7.1 assumed the hole was by the hinge, which drew the case upside down.)
    static func hingeEdge(size: CGSize, insets: UIEdgeInsets) -> Edge {
        if size.height > size.width { return insets.left > insets.right ? .right : .left }
        return insets.left > insets.right ? .bottom : .top
    }

    let edge: Edge
    /// The screen in the hinge-on-top frame: wider than tall whenever the phone is shut.
    let canvas: CGSize
    let lid: CGRect
    let hinge: CGRect
    let panel: CGRect
    let powerLight: CGRect
    let chargeLight: CGRect
    let corner: CGFloat

    init(size: CGSize, insets: UIEdgeInsets) {
        edge = Self.hingeEdge(size: size, insets: insets)
        canvas = edge == .top || edge == .bottom ? size : CGSize(width: size.height, height: size.width)
        let width = canvas.width, height = canvas.height
        lid = CGRect(origin: .zero, size: canvas)
        corner = SkinLayout.displayCornerRadius(size: size, insets: insets).clamped(to: 12...min(width, height) / 4)
        let hingeHeight = (height * 0.12).rounded()
        hinge = CGRect(x: corner, y: 0, width: width - corner * 2, height: hingeHeight)
        panel = CGRect(x: width * 0.07, y: hinge.maxY + height * 0.07,
                       width: width * 0.86, height: height - hinge.maxY - height * 0.14)
        let dot = max(6, (hingeHeight * 0.18).rounded())
        let y = hinge.midY - dot / 2
        chargeLight = CGRect(x: hinge.maxX - hingeHeight * 0.9 - dot, y: y, width: dot, height: dot)
        powerLight = CGRect(x: chargeLight.minX - dot * 2.6, y: y, width: dot, height: dot)
    }

    /// Turns the hinge-on-top frame onto a screen `size` across.
    func transform(for size: CGSize) -> CGAffineTransform {
        switch edge {
        case .top: return .identity
        case .bottom: return CGAffineTransform(translationX: size.width, y: size.height).rotated(by: .pi)
        case .right: return CGAffineTransform(translationX: size.width, y: 0).rotated(by: .pi / 2)
        case .left: return CGAffineTransform(translationX: 0, y: size.height).rotated(by: -.pi / 2)
        }
    }

    /// A part's place on screen.
    func onScreen(_ rect: CGRect, size: CGSize) -> CGRect { rect.applying(transform(for: size)) }
}

private extension CGFloat {
    func clamped(to range: ClosedRange<CGFloat>) -> CGFloat { Swift.min(Swift.max(self, range.lowerBound), range.upperBound) }
}

/// The closed console, drawn in the skin's colour: no words, no marks. Touches do nothing.
final class ClosedLidView: UIView {
    var style: SkinStyle { didSet { setNeedsDisplay() } }

    init(style: SkinStyle) {
        self.style = style
        super.init(frame: .zero)
        backgroundColor = .black
        contentMode = .redraw
        NotificationCenter.default.addObserver(self, selector: #selector(batteryChanged),
                                               name: UIDevice.batteryStateDidChangeNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(batteryChanged),
                                               name: UIDevice.batteryLevelDidChangeNotification, object: nil)
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    @objc private func batteryChanged() { DispatchQueue.main.async { self.setNeedsDisplay() } }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        let l = ClosedLidLayout(size: bounds.size, insets: safeAreaInsets)
        let top = style.bodyTop, bottom = style.bodyBottom
        let light = SkinStyle.luma(top) > 0.55
        let lid = UIBezierPath(roundedRect: l.lid, cornerRadius: l.corner)
        // Drawn hinge-on-top, then turned to the phone's hinge.
        ctx.concatenate(l.transform(for: bounds.size))

        bottom.setFill(); lid.fill()
        ctx.saveGState()
        lid.addClip()
        linear(ctx, [SkinView.mix(top, .white, 0.08), top, bottom], from: l.lid.minY, to: l.lid.maxY)
        // A broad diagonal sheen across the lid.
        let sheen = UIBezierPath()
        sheen.move(to: CGPoint(x: l.lid.minX, y: l.lid.minY))
        sheen.addLine(to: CGPoint(x: l.lid.minX + l.lid.width * 0.55, y: l.lid.minY))
        sheen.addLine(to: CGPoint(x: l.lid.minX + l.lid.width * 0.25, y: l.lid.maxY))
        sheen.addLine(to: CGPoint(x: l.lid.minX, y: l.lid.maxY))
        UIColor.white.withAlphaComponent(light ? 0.12 : 0.06).setFill()
        sheen.fill()
        ctx.restoreGState()

        // The raised panel: a faint step with a highlight along its top edge and a shade below.
        let panel = UIBezierPath(roundedRect: l.panel, cornerRadius: l.corner * 0.7)
        ctx.saveGState()
        panel.addClip()
        linear(ctx, [SkinView.mix(top, .white, light ? 0.14 : 0.1), SkinView.mix(bottom, .white, 0.03)],
               from: l.panel.minY, to: l.panel.maxY)
        // Fine brushed lines, barely there.
        UIColor.white.withAlphaComponent(light ? 0.05 : 0.025).setStroke()
        var y = l.panel.minY + 3
        while y < l.panel.maxY {
            let line = UIBezierPath()
            line.move(to: CGPoint(x: l.panel.minX, y: y)); line.addLine(to: CGPoint(x: l.panel.maxX, y: y))
            line.lineWidth = 0.6; line.stroke()
            y += 3
        }
        ctx.restoreGState()
        panel.lineWidth = 1.5
        SkinView.shade(bottom, 0.7).withAlphaComponent(0.5).setStroke()
        panel.stroke()
        let panelTop = UIBezierPath(roundedRect: l.panel.insetBy(dx: 1, dy: 1), cornerRadius: l.corner * 0.7)
        panelTop.lineWidth = 1
        UIColor.white.withAlphaComponent(light ? 0.45 : 0.18).setStroke()
        ctx.saveGState()
        ctx.clip(to: CGRect(x: l.panel.minX, y: l.panel.minY, width: l.panel.width, height: l.corner * 0.7 + 1))
        panelTop.stroke()
        ctx.restoreGState()

        // The hinge: a rounded bar, lit along its top like a cylinder.
        let hinge = UIBezierPath(roundedRect: l.hinge, cornerRadius: l.hinge.height / 2)
        ctx.saveGState()
        hinge.addClip()
        let hingeBase = SkinView.shade(bottom, 0.8)
        linear(ctx, [SkinView.mix(hingeBase, .white, 0.22), hingeBase, SkinView.shade(hingeBase, 0.6)],
               from: l.hinge.minY, to: l.hinge.maxY)
        ctx.restoreGState()
        hinge.lineWidth = 1
        SkinView.shade(bottom, 0.45).setStroke()
        hinge.stroke()

        // Edge highlight round the case, brighter along the top.
        lid.lineWidth = 1.5
        UIColor.black.withAlphaComponent(0.35).setStroke()
        lid.stroke()
        let rim = UIBezierPath(roundedRect: l.lid.insetBy(dx: 1.5, dy: 1.5), cornerRadius: max(l.corner - 1.5, 0))
        rim.lineWidth = 1
        UIColor.white.withAlphaComponent(light ? 0.5 : 0.22).setStroke()
        rim.stroke()

        // The lights: power green (red when low), charge amber while charging, green when full.
        let battery = BatteryStatus.current
        led(l.powerLight, color: battery.isLow ? UIColor(red: 0.95, green: 0.15, blue: 0.12, alpha: 1) : style.led, lit: true)
        led(l.chargeLight, color: battery.chargeColor ?? UIColor(red: 0.85, green: 0.5, blue: 0.2, alpha: 1),
            lit: battery.chargeColor != nil)
    }

    private func led(_ rect: CGRect, color: UIColor, lit: Bool) {
        UIColor.black.withAlphaComponent(0.55).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -1.5, dy: -1.5)).fill()
        guard lit else {
            SkinView.shade(color, 0.35).setFill()
            UIBezierPath(ovalIn: rect).fill()
            return
        }
        color.withAlphaComponent(0.22).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -4, dy: -4)).fill()
        color.setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).fill()
    }

    private func linear(_ ctx: CGContext, _ colors: [UIColor], from y0: CGFloat, to y1: CGFloat) {
        guard let gradient = CGGradient(colorsSpace: CGColorSpaceCreateDeviceRGB(), colors: colors.map(\.cgColor) as CFArray,
                                        locations: nil) else { return }
        ctx.drawLinearGradient(gradient, start: CGPoint(x: 0, y: y0), end: CGPoint(x: 0, y: y1), options: [])
    }
}

/// The closed case for SwiftUI.
struct ClosedLid: UIViewRepresentable {
    let style: SkinStyle

    func makeUIView(context: Context) -> ClosedLidView { ClosedLidView(style: style) }
    func updateUIView(_ view: ClosedLidView, context: Context) { view.style = style }
}
