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

/// Where the closed case's parts go on the cover screen: the lid, as large as fits in the
/// console's own proportions, the hinge across its top edge, the lid's raised panel and the
/// power and charge lights at the hinge's right end.
struct ClosedLidLayout {
    static let aspect: CGFloat = 1.37

    let lid: CGRect
    let hinge: CGRect
    let panel: CGRect
    let powerLight: CGRect
    let chargeLight: CGRect
    var corner: CGFloat { lid.width * 0.07 }

    init(size: CGSize, insets: UIEdgeInsets) {
        // The cover screen's side inset is only its camera, a small hole in one corner:
        // the case may use that side, kept clear of the hole itself.
        let margin: CGFloat = 14
        let area = CGRect(origin: .zero, size: size)
            .inset(by: UIEdgeInsets(top: max(insets.top, margin), left: margin, bottom: max(insets.bottom, margin), right: margin))
        var width = min(area.width, area.height * Self.aspect)
        var box = CGRect(x: area.midX - width / 2, y: area.midY - width / Self.aspect / 2, width: width, height: width / Self.aspect)
        if let camera = SkinLayout.coverCamera(size: size, insets: insets), box.intersects(camera) {
            // Slide away from the hole as far as there's room, then shrink if it still overlaps.
            let away: CGFloat = camera.midX < size.width / 2 ? 1 : -1
            let slack = (area.width - width) / 2
            let need = away > 0 ? camera.maxX - box.minX : box.maxX - camera.minX
            box.origin.x += away * min(slack, need)
            if box.intersects(camera) {
                let over = away > 0 ? camera.maxX - box.minX : box.maxX - camera.minX
                width -= over
                box = CGRect(x: away > 0 ? camera.maxX : camera.minX - width, y: area.midY - width / Self.aspect / 2,
                             width: width, height: width / Self.aspect)
            }
        }
        let height = width / Self.aspect
        lid = box.integral
        let hingeHeight = (height * 0.12).rounded()
        hinge = CGRect(x: lid.minX + width * 0.035, y: lid.minY, width: width * 0.93, height: hingeHeight)
        panel = CGRect(x: lid.minX + width * 0.06, y: hinge.maxY + height * 0.06,
                       width: width * 0.88, height: lid.maxY - hinge.maxY - height * 0.12)
        let dot = max(5, (hingeHeight * 0.18).rounded())
        let y = hinge.midY - dot / 2
        chargeLight = CGRect(x: hinge.maxX - hingeHeight * 0.9 - dot, y: y, width: dot, height: dot)
        powerLight = CGRect(x: chargeLight.minX - dot * 2.6, y: y, width: dot, height: dot)
    }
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

        // The case, with a soft shadow under it.
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 6), blur: 18, color: UIColor.black.withAlphaComponent(0.6).cgColor)
        bottom.setFill(); lid.fill()
        ctx.restoreGState()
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
        let rim = UIBezierPath(roundedRect: l.lid.insetBy(dx: 1.5, dy: 1.5), cornerRadius: l.corner - 1.5)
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
