// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// Drawing for the DS skins (laid out in DSSkinLayout.swift). The clamshell is
/// glossy: a lid with speaker grilles, a hinge with the wordmark, a lower half
/// with rounded shoulders, power lights and shiny keys. The compact pad is
/// matte: a soft pastel shell, an inset panel for the screens, and chunky
/// outlined controls.
extension SkinView {
    /// The colours one DS skin is drawn in, worked out from the skin style.
    struct DSPalette {
        var top: UIColor
        var bottom: UIColor
        /// Compact: the light fill of the controls, their dark outline and lettering.
        var fill: UIColor
        var outline: UIColor
        var light: Bool
        /// Compact: the lettering on the keys and the printed names: white, unless the keys are too pale.
        var ink: UIColor { SkinStyle.luma(fill) > 0.76 ? SkinView.mix(fill, outline, 0.72) : UIColor(white: 1, alpha: 0.95) }

        init(style: SkinStyle, compact: Bool) {
            light = SkinStyle.luma(style.bodyTop) > 0.55
            if compact {
                // A softer, chalkier version of the body colour.
                top = SkinView.mix(style.bodyTop, .white, 0.16)
                bottom = SkinView.mix(style.bodyBottom, .white, 0.08)
                let veryDark = SkinStyle.luma(style.bodyTop) < 0.2
                // Keys a little lighter than the shell, glossy, ringed in a deep shade of it.
                fill = SkinView.mix(style.bodyTop, .white, light ? 0.12 : (veryDark ? 0.62 : 0.36))
                outline = SkinView.mix(SkinView.shade(style.bodyBottom, 0.36), .black, light ? 0.15 : 0.35)
            } else {
                top = style.bodyTop
                bottom = style.bodyBottom
                fill = style.key
                outline = SkinView.shade(style.bodyBottom, 0.45)
            }
        }
    }

    static func mix(_ a: UIColor, _ b: UIColor, _ t: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        a.getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        b.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        return UIColor(red: r1 + (r2 - r1) * t, green: g1 + (g2 - g1) * t, blue: b1 + (b2 - b1) * t, alpha: a1 + (a2 - a1) * t)
    }

    func drawDS(_ ctx: CGContext) {
        let compact = layout.dsLook == .compact
        let palette = DSPalette(style: style, compact: compact)

        // The shell, everywhere but the screens.
        ctx.saveGState()
        let outside = UIBezierPath(rect: bounds)
        for screen in [layout.upperScreen, layout.lowerScreen] where !screen.isEmpty {
            outside.append(UIBezierPath(rect: screen))
        }
        outside.usesEvenOddFillRule = true
        outside.addClip()
        if compact {
            drawCompactShell(ctx, palette)
        } else {
            drawClamshellShell(ctx, palette)
        }
        ctx.restoreGState()

        faded(ctx, layout.controlOpacity) {
            if compact {
                drawCompactControls(ctx, palette)
            } else {
                drawClamshellControls(ctx, palette)
            }
        }
    }

    // MARK: Clamshell shell

    private func drawClamshellShell(_ ctx: CGContext, _ p: DSPalette) {
        UIColor.black.setFill()
        UIRectFill(bounds)
        if layout.landscape {
            glossyPanel(ctx, UIBezierPath(rect: bounds), bounds, p)
            // Each screen in its own dark glass, a thin groove in the shell between them.
            for frame in [layout.upperBezel, layout.lowerBezel] where !frame.isEmpty {
                darkGlass(ctx, UIBezierPath(roundedRect: frame, cornerRadius: 6), frame)
            }
            let middle = (layout.upperBezel.maxX + layout.lowerBezel.minX) / 2
            let groove = CGRect(x: middle - 1, y: layout.panel.minY, width: 2, height: layout.panel.height)
            Self.shade(p.bottom, 0.6).setFill()
            UIRectFill(groove)
            UIColor.white.withAlphaComponent(p.light ? 0.5 : 0.15).setFill()
            UIRectFill(groove.offsetBy(dx: 2, dy: 0).insetBy(dx: 0.5, dy: 0))
            drawEmbossedWordmark(layout.wordmark, on: Self.shade(p.top, 0.98), size: 14)
            drawPowerLights(compactRow: true)
            return
        }

        // The lid and the lower half, glossy, edge to edge (the display rounds the outer
        // corners), rounded where they meet the hinge, a dark seam between.
        Self.shade(p.bottom, 0.35).setFill()
        UIRectFill(bounds)
        let radius = min(layout.lid.width, layout.lid.height) * 0.05
        for (i, part) in [layout.lid, layout.base].enumerated() where !part.isEmpty {
            let path = i == 0 ? Self.roundedPath(part, tl: 0, tr: 0, br: radius, bl: radius)
                              : Self.roundedPath(part, tl: radius, tr: radius, br: 0, bl: 0)
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 4, color: UIColor.black.withAlphaComponent(0.5).cgColor)
            p.bottom.setFill()
            path.fill()
            ctx.restoreGState()
            glossyPanel(ctx, path, part, p)
        }

        // The hinge: a rounded bar, split by two seams, the wordmark pressed into its middle.
        let hinge = layout.hinge
        let bar = UIBezierPath(roundedRect: hinge, cornerRadius: hinge.height / 2)
        ctx.saveGState()
        bar.addClip()
        Self.linear(ctx, colors: [Self.shade(p.bottom, 0.62), Self.shade(p.top, 0.98), Self.shade(p.bottom, 0.8), Self.shade(p.bottom, 0.5)],
                    from: CGPoint(x: 0, y: hinge.minY), to: CGPoint(x: 0, y: hinge.maxY))
        for seam in layout.hingeSeams {
            UIColor.black.withAlphaComponent(0.4).setFill()
            UIRectFill(CGRect(x: seam - 0.75, y: hinge.minY, width: 1.5, height: hinge.height))
            UIColor.white.withAlphaComponent(0.14).setFill()
            UIRectFill(CGRect(x: seam + 0.75, y: hinge.minY, width: 1, height: hinge.height))
        }
        ctx.restoreGState()
        drawEmbossedWordmark(layout.wordmark, on: Self.shade(p.top, 0.95), size: min(13, hinge.height * 0.5))

        // The screens' frames, the speakers and the lights.
        for frame in [layout.upperBezel, layout.lowerBezel] where !frame.isEmpty {
            darkGlass(ctx, UIBezierPath(roundedRect: frame, cornerRadius: 11), frame)
        }
        for grille in layout.speakers { drawGrille(grille, p) }
        for mark in layout.speakerMarks {
            UIColor.white.withAlphaComponent(p.light ? 0.6 : 0.14).setFill()
            UIBezierPath(roundedRect: mark.offsetBy(dx: 0, dy: 0.8), cornerRadius: 1).fill()
            Self.shade(p.bottom, 0.45).setFill()
            UIBezierPath(roundedRect: mark, cornerRadius: 1).fill()
        }
        drawPowerLights(compactRow: false)
    }

    /// Shiny plastic: the body's gradient, a soft sheen across the upper part and a
    /// lit edge along the top.
    private func glossyPanel(_ ctx: CGContext, _ path: UIBezierPath, _ rect: CGRect, _ p: DSPalette) {
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.shade(p.top, 1.06), p.top, p.bottom],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        // A broad, faint reflection sweeping down from the top left.
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(p.light ? 0.22 : 0.13), UIColor.white.withAlphaComponent(0.03),
                                  UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.minX + rect.width * 0.55, y: rect.minY + rect.height * 0.7))
        // Bevel: light along the top edge, shade along the bottom.
        UIColor.white.withAlphaComponent(p.light ? 0.5 : 0.2).setFill()
        UIRectFill(CGRect(x: rect.minX, y: rect.minY, width: rect.width, height: 1))
        Self.linear(ctx, colors: [UIColor.black.withAlphaComponent(0), UIColor.black.withAlphaComponent(0.12)],
                    from: CGPoint(x: 0, y: rect.maxY - min(rect.height * 0.25, 120)), to: CGPoint(x: 0, y: rect.maxY))
        ctx.restoreGState()
    }

    /// The dark glass round a screen, set into the shell: shadowed at the top, lit
    /// along its lower lip, stepping down to the screen.
    private func darkGlass(_ ctx: CGContext, _ path: UIBezierPath, _ rect: CGRect) {
        let lip = path.copy() as! UIBezierPath
        lip.apply(CGAffineTransform(translationX: 0, y: 1.2))
        UIColor.white.withAlphaComponent(0.22).setFill()
        lip.fill()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: -1), blur: 2, color: UIColor.black.withAlphaComponent(0.5).cgColor)
        UIColor(white: 0.06, alpha: 1).setFill()
        path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [UIColor(white: 0.17, alpha: 1), UIColor(white: 0.08, alpha: 1)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        // A faint reflection in the glass, top left.
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.07), UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.minX + rect.width * 0.4, y: rect.minY + rect.height * 0.5))
        let edge = path.copy() as! UIBezierPath
        edge.lineWidth = 1.5
        UIColor.white.withAlphaComponent(0.08).setStroke()
        edge.stroke()
        ctx.restoreGState()
        // The screen sits a step below the glass.
        for screen in [layout.upperScreen, layout.lowerScreen] where rect.contains(screen) {
            let step = UIBezierPath(rect: screen.insetBy(dx: -1, dy: -1))
            step.lineWidth = 2
            UIColor.black.setStroke()
            step.stroke()
        }
    }

    /// A speaker grille: two columns of three holes, a small square mark below.
    private func drawGrille(_ rect: CGRect, _ p: DSPalette) {
        let hole = min(6, rect.width * 0.42)
        let dx = rect.width - hole, dy = (rect.height - hole) / 2
        for col in 0..<2 {
            for row in 0..<3 {
                let r = CGRect(x: rect.minX + CGFloat(col) * dx, y: rect.minY + CGFloat(row) * dy, width: hole, height: hole)
                UIColor.white.withAlphaComponent(p.light ? 0.6 : 0.16).setFill()
                UIBezierPath(ovalIn: r.offsetBy(dx: 0, dy: 0.9)).fill()
                Self.shade(p.bottom, 0.3).setFill()
                UIBezierPath(ovalIn: r).fill()
            }
        }
    }

    /// The power light and the charge light, each named, following the battery: power green
    /// (red when low and unplugged), charge amber while charging, green when full, off
    /// otherwise. Upright on the clamshell, a small cluster of holes sits between them.
    private func drawPowerLights(compactRow: Bool) {
        guard !layout.powerLight.isEmpty else { return }
        let labelColor = style.label.withAlphaComponent(0.75)
        let battery = BatteryStatus.current
        drawLED(layout.powerLight)
        drawLED(layout.chargeLight, color: battery.chargeColor ?? UIColor(red: 0.85, green: 0.5, blue: 0.2, alpha: 1),
                lit: battery.chargeColor != nil)
        for label in layout.lightLabels {
            drawText(label.text, in: label.frame, font: SkinLayout.lightFont, color: labelColor,
                     align: compactRow ? .right : .center, kern: 1)
        }
        guard !compactRow else { return }
        let row = layout.ledRow
        // A little cluster of holes between them.
        let centre = CGPoint(x: row.midX, y: row.midY)
        for (dx, dy) in [(0.0, 0.0), (-4.0, -4.0), (4.0, -4.0), (-4.0, 4.0), (4.0, 4.0)] {
            let hole = CGRect(x: centre.x + dx - 1.3, y: centre.y + dy - 1.3, width: 2.6, height: 2.6)
            UIColor.black.withAlphaComponent(0.5).setFill()
            UIBezierPath(ovalIn: hole).fill()
        }
    }

    /// The wordmark pressed into the plastic: darker letters with a lit lower edge.
    private func drawEmbossedWordmark(_ rect: CGRect, on surface: UIColor, size: CGFloat) {
        guard !rect.isEmpty else { return }
        let light = SkinStyle.luma(surface) > 0.55
        // Pressed in: on light plastic darker letters lit below; on dark, paler ones shadowed above.
        drawText("POCKETPLAY", in: rect, font: UIFont.systemFont(ofSize: size, weight: .heavy),
                 color: light ? Self.shade(surface, 0.6) : Self.shade(surface, 1.3),
                 kern: 3.5, shadow: light ? (UIColor.white.withAlphaComponent(0.6), CGSize(width: 0, height: 1))
                                          : (UIColor.black.withAlphaComponent(0.55), CGSize(width: 0, height: -1)))
    }

    // MARK: Clamshell controls

    private func drawClamshellControls(_ ctx: CGContext, _ p: DSPalette) {
        drawGlossyShoulder(ctx, layout.l, "L")
        drawGlossyShoulder(ctx, layout.r, "R")
        drawGlossyDPad(ctx, layout.dpad)
        if !layout.circlePad.isEmpty { drawCirclePad(ctx, layout.circlePad, part: .well) }
        for (rect, letter, button) in [(layout.x, "X", GameButton.x), (layout.y, "Y", .y), (layout.a, "A", .a), (layout.b, "B", .b)] {
            drawGlossyKey(ctx, rect, letter: letter, color: style.keyColor(button))
        }
        drawRoundKey(ctx, layout.menu, label: "MENU", fill: style.pill, outline: nil, glyph: "≡")
        if !layout.home.isEmpty { drawRoundKey(ctx, layout.home, label: "HOME", fill: style.pill, outline: nil, glyph: "⌂") }
        drawRoundKey(ctx, layout.select, label: "SELECT", fill: style.pill, outline: nil, glyph: nil)
        drawRoundKey(ctx, layout.start, label: "START", fill: style.pill, outline: nil, glyph: nil)
        for label in layout.keyLabels {
            drawText(label.text, in: label.frame, font: SkinLayout.dsLabelFont.withSize(label.size),
                     color: style.label, kern: SkinLayout.dsLabelKern)
        }
    }

    private func drawGlossyShoulder(_ ctx: CGContext, _ rect: CGRect, _ label: String) {
        guard !rect.isEmpty else { return }
        let path = UIBezierPath(roundedRect: rect, cornerRadius: min(rect.height / 2, 16))
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 5, color: UIColor.black.withAlphaComponent(0.4).cgColor)
        Self.shade(style.shoulder, 0.7).setFill()
        path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.shade(style.shoulder, 1.12), style.shoulder, Self.shade(style.shoulder, 0.78)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        // Sheen over the upper half.
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.28), UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.midY))
        ctx.restoreGState()
        let rim = path.copy() as! UIBezierPath
        rim.lineWidth = 1
        UIColor.black.withAlphaComponent(0.25).setStroke()
        rim.stroke()
        let dark = SkinStyle.luma(style.shoulder) < 0.5
        drawText(label, in: rect, size: 15, color: dark ? UIColor(white: 1, alpha: 0.85) : UIColor.black.withAlphaComponent(0.55),
                 weight: .heavy, shadow: (dark ? UIColor.black.withAlphaComponent(0.4) : UIColor.white.withAlphaComponent(0.5),
                                          CGSize(width: 0, height: 1)))
    }

    private func drawGlossyDPad(_ ctx: CGContext, _ rect: CGRect) {
        guard !rect.isEmpty else { return }
        let cross = Self.crossPath(rect, radius: 5)
        // A shallow round socket under it.
        UIColor.black.withAlphaComponent(0.14).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -rect.width * 0.04, dy: -rect.height * 0.04)).fill()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 4), blur: 6, color: UIColor.black.withAlphaComponent(0.5).cgColor)
        style.dpad.setFill()
        cross.fill()
        ctx.restoreGState()
        ctx.saveGState()
        cross.addClip()
        Self.linear(ctx, colors: [Self.shade(style.dpad, 1.25), style.dpad, Self.shade(style.dpad, 0.7)],
                    from: CGPoint(x: rect.midX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.maxY))
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.16), UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: rect.minX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.midY))
        ctx.restoreGState()
        let rim = cross.copy() as! UIBezierPath
        rim.lineWidth = 1
        UIColor.white.withAlphaComponent(0.12).setStroke()
        rim.stroke()
        drawTicks(rect, color: UIColor.white.withAlphaComponent(0.4), shadow: UIColor.black.withAlphaComponent(0.5), width: 2)
        // A dimple in the middle.
        let arm = rect.width / 3
        let dimple = CGRect(x: rect.midX - arm * 0.22, y: rect.midY - arm * 0.22, width: arm * 0.44, height: arm * 0.44)
        ctx.saveGState()
        UIBezierPath(ovalIn: dimple).addClip()
        Self.linear(ctx, colors: [Self.shade(style.dpad, 0.6), Self.shade(style.dpad, 1.15)],
                    from: CGPoint(x: dimple.midX, y: dimple.minY), to: CGPoint(x: dimple.midX, y: dimple.maxY))
        ctx.restoreGState()
    }

    /// A short line in the middle of each arm of a d-pad, pointing along it.
    private func drawTicks(_ rect: CGRect, color: UIColor, shadow: UIColor?, width: CGFloat) {
        let arm = rect.width / 3
        let c = CGPoint(x: rect.midX, y: rect.midY)
        for (dx, dy) in [(0.0, -1.0), (0.0, 1.0), (-1.0, 0.0), (1.0, 0.0)] {
            let from = CGPoint(x: c.x + dx * arm * 0.95, y: c.y + dy * arm * 0.95)
            let to = CGPoint(x: c.x + dx * arm * 1.3, y: c.y + dy * arm * 1.3)
            let line = UIBezierPath()
            line.move(to: from)
            line.addLine(to: to)
            line.lineWidth = width
            line.lineCapStyle = .round
            if let shadow {
                let under = line.copy() as! UIBezierPath
                under.apply(CGAffineTransform(translationX: 0, y: -1))
                shadow.setStroke()
                under.stroke()
            }
            color.setStroke()
            line.stroke()
        }
    }

    /// A round, shiny key: shaded from light to dark, a soft sheen over its top half.
    private func drawGlossyKey(_ ctx: CGContext, _ rect: CGRect, letter: String, color: UIColor) {
        guard !rect.isEmpty else { return }
        let circle = UIBezierPath(ovalIn: rect)
        UIColor.black.withAlphaComponent(0.16).setFill()
        UIBezierPath(ovalIn: rect.insetBy(dx: -3, dy: -3).offsetBy(dx: 0, dy: 1)).fill()
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 3), blur: 5, color: UIColor.black.withAlphaComponent(0.45).cgColor)
        Self.shade(color, 0.65).setFill()
        circle.fill()
        ctx.restoreGState()
        let face = rect.insetBy(dx: 1.2, dy: 1.2)
        ctx.saveGState()
        UIBezierPath(ovalIn: face).addClip()
        Self.linear(ctx, colors: [Self.shade(color, 1.12), color, Self.shade(color, 0.74)],
                    from: CGPoint(x: face.midX, y: face.minY), to: CGPoint(x: face.midX, y: face.maxY))
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.3), UIColor.white.withAlphaComponent(0)],
                    from: CGPoint(x: face.midX, y: face.minY), to: CGPoint(x: face.midX, y: face.minY + face.height * 0.5))
        ctx.restoreGState()
        let dark = SkinStyle.luma(color) < 0.5
        let text = style.faceKeys == nil && !dark ? style.keyText : (dark ? UIColor(white: 1, alpha: 0.88) : UIColor(white: 0.15, alpha: 0.85))
        drawText(letter, in: rect, size: rect.width * 0.4, color: text, weight: .heavy,
                 shadow: (dark ? UIColor.black.withAlphaComponent(0.5) : UIColor.white.withAlphaComponent(0.6),
                          CGSize(width: 0, height: dark ? 1 : -1)))
    }

    /// A small round key with its name printed underneath. With an outline (the
    /// compact pad) it's drawn flat and chunky; without, glossy.
    private func drawRoundKey(_ ctx: CGContext, _ rect: CGRect, label: String, fill: UIColor, outline: UIColor?, glyph: String?) {
        guard !rect.isEmpty else { return }
        let circle = UIBezierPath(ovalIn: rect)
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: outline == nil ? 2 : 1.5), blur: outline == nil ? 4 : 2,
                      color: UIColor.black.withAlphaComponent(outline == nil ? 0.45 : 0.25).cgColor)
        Self.shade(fill, 0.75).setFill()
        circle.fill()
        ctx.restoreGState()
        ctx.saveGState()
        circle.addClip()
        Self.linear(ctx, colors: [Self.shade(fill, outline == nil ? 1.25 : 1.15), fill, Self.shade(fill, 0.85)],
                    from: CGPoint(x: rect.midX, y: rect.minY), to: CGPoint(x: rect.midX, y: rect.maxY))
        ctx.restoreGState()
        let line = outline ?? UIColor.black.withAlphaComponent(0.35)
        let ring = UIBezierPath(ovalIn: rect.insetBy(dx: outline == nil ? 0.5 : 1, dy: outline == nil ? 0.5 : 1))
        ring.lineWidth = outline == nil ? 1 : 2
        line.setStroke()
        ring.stroke()
        let ink = outline ?? (SkinStyle.luma(fill) < 0.5 ? UIColor(white: 1, alpha: 0.7) : UIColor(white: 0.1, alpha: 0.7))
        if let glyph {
            drawText(glyph, in: rect, size: rect.height * 0.5, color: ink, weight: .bold)
        }
        // Named beside it where the layout says so, otherwise underneath.
        guard layout.keyLabels.isEmpty else { return }
        let printed = outline ?? style.label
        drawText(label, in: CGRect(x: rect.midX - 40, y: rect.maxY + 2, width: 80, height: SkinLayout.dsKeyLabel - 2),
                 font: UIFont.systemFont(ofSize: 8.5, weight: .heavy), color: printed, kern: 1)
    }

    // MARK: Compact shell

    private func drawCompactShell(_ ctx: CGContext, _ p: DSPalette) {
        // Matte: a soft vertical gradient, darker towards the bottom.
        Self.linear(ctx, colors: [p.top, p.bottom], from: .zero, to: CGPoint(x: 0, y: bounds.height))
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(p.light ? 0.25 : 0.08), UIColor.white.withAlphaComponent(0)],
                    from: .zero, to: CGPoint(x: 0, y: bounds.height * 0.35))

        // The panel: a raised plate a touch lighter than the shell, with a fine rim.
        let panel = layout.panel
        guard !panel.isEmpty else { return }
        let path = UIBezierPath(roundedRect: panel, cornerRadius: 18)
        let shellAt = { (y: CGFloat) in Self.mix(p.top, p.bottom, min(max(y / max(self.bounds.height, 1), 0), 1)) }
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.12).cgColor)
        shellAt(panel.midY).setFill()
        path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.mix(shellAt(panel.minY), .white, 0.12), Self.mix(shellAt(panel.maxY), .white, 0.05)],
                    from: CGPoint(x: 0, y: panel.minY), to: CGPoint(x: 0, y: panel.maxY))
        ctx.restoreGState()
        let rim = UIBezierPath(roundedRect: panel.insetBy(dx: 0.5, dy: 0.5), cornerRadius: 17.5)
        rim.lineWidth = 1
        p.outline.withAlphaComponent(0.28).setStroke()
        rim.stroke()

        // Each screen in a thin frame, a deep shade of the shell.
        for frame in [layout.upperBezel, layout.lowerBezel] where !frame.isEmpty {
            let bezel = UIBezierPath(roundedRect: frame, cornerRadius: 3)
            Self.mix(p.outline, .black, 0.35).setFill()
            bezel.fill()
        }
        drawPowerLights(compactRow: true)
    }

    // MARK: Compact controls

    private func drawCompactControls(_ ctx: CGContext, _ p: DSPalette) {
        drawTab(ctx, layout.l, "L", leftSide: true, p)
        drawTab(ctx, layout.r, "R", leftSide: false, p)
        drawChunkyDPad(ctx, layout.dpad, p)
        drawChunkyCirclePad(ctx, layout.circlePad, p, part: .well)
        for (rect, letter) in [(layout.x, "X"), (layout.y, "Y"), (layout.a, "A"), (layout.b, "B")] {
            drawChunkyKey(ctx, rect, letter: letter, p)
        }
        let keys = [layout.menu, layout.home, layout.start, layout.select].filter { !$0.isEmpty }
        for rect in keys {
            // Round keys, or a pill when the key is wider than tall (its name printed on it).
            let shape = rect.insetBy(dx: 1, dy: 1)
            let path = rect.width > rect.height + 1
                ? UIBezierPath(roundedRect: shape, cornerRadius: shape.height / 2) : UIBezierPath(ovalIn: shape)
            chunky(ctx, path, rect, p, lineWidth: 1.8)
        }
        let printed = SkinStyle.luma(p.bottom) > 0.74 ? Self.mix(p.bottom, p.outline, 0.7) : UIColor(white: 1, alpha: 0.92)
        let onKey = Self.mix(p.fill, .black, 0.62)
        for label in layout.keyLabels {
            let inside = keys.contains { $0.contains(CGPoint(x: label.frame.midX, y: label.frame.midY)) }
            drawText(label.text, in: label.frame, font: SkinLayout.dsLabelFont.withSize(label.size),
                     color: inside ? onKey : printed, kern: SkinLayout.dsLabelKern)
        }
    }

    /// Glossy: the fill, a bright sheen over the top half, a shadow beneath, a dark ring.
    private func chunky(_ ctx: CGContext, _ path: UIBezierPath, _ rect: CGRect, _ p: DSPalette, lineWidth: CGFloat = 2.5) {
        ctx.saveGState()
        ctx.setShadow(offset: CGSize(width: 0, height: 2.5), blur: 3.5, color: UIColor.black.withAlphaComponent(0.28).cgColor)
        p.fill.setFill()
        path.fill()
        ctx.restoreGState()
        ctx.saveGState()
        path.addClip()
        Self.linear(ctx, colors: [Self.shade(p.fill, 1.08), p.fill, Self.shade(p.fill, 0.84)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        Self.linear(ctx, colors: [UIColor.white.withAlphaComponent(0.5), UIColor.white.withAlphaComponent(0.12)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.minY + rect.height * 0.48))
        // A soft rim of shade along the bottom edge.
        let inner = path.copy() as! UIBezierPath
        inner.apply(CGAffineTransform(translationX: 0, y: -2))
        let rim = UIBezierPath(rect: rect.insetBy(dx: -10, dy: -10))
        rim.append(inner)
        rim.usesEvenOddFillRule = true
        Self.shade(p.fill, 0.78).withAlphaComponent(0.6).setFill()
        rim.fill()
        ctx.restoreGState()
        path.lineWidth = lineWidth
        path.lineJoinStyle = .round
        p.outline.setStroke()
        path.stroke()
    }

    /// L or R: a tab under the touch screen's corner, rounded on its outer bottom and inner top;
    /// held sideways, a squared-off key with only its corners softened.
    private func drawTab(_ ctx: CGContext, _ rect: CGRect, _ label: String, leftSide: Bool, _ p: DSPalette) {
        guard !rect.isEmpty else { return }
        let round = min(rect.height * 0.7, 18)
        let body = rect.insetBy(dx: 1.2, dy: 1.2)
        let square = layout.mode == .landscape
        let path = square
            ? UIBezierPath(roundedRect: body, cornerRadius: Self.squareTabCorner)
            : leftSide
            ? Self.roundedPath(body, tl: 2, tr: round, br: 3, bl: round)
            : Self.roundedPath(body, tl: round, tr: 2, br: round, bl: 3)
        chunky(ctx, path, rect, p, lineWidth: 2.2)
        drawText(label, in: rect.offsetBy(dx: 0, dy: -0.5), size: min(rect.height * 0.55, 16),
                 color: Self.mix(p.fill, p.outline, 0.6), weight: .semibold)
    }

    /// The corner radius of L and R held sideways.
    static let squareTabCorner: CGFloat = 4

    private func drawChunkyDPad(_ ctx: CGContext, _ rect: CGRect, _ p: DSPalette) {
        guard !rect.isEmpty else { return }
        let cross = Self.crossPath(rect.insetBy(dx: 1.5, dy: 1.5), radius: 6)
        chunky(ctx, cross, rect, p, lineWidth: 3)
        drawTicks(rect, color: p.ink, shadow: p.outline.withAlphaComponent(0.45), width: 3)
    }

    /// The 3DS circle pad: a sunken ring in the shell and a round, slightly dished cap.
    func drawChunkyCirclePad(_ ctx: CGContext, _ rect: CGRect, _ p: DSPalette, part: CirclePadPart = .both) {
        guard !rect.isEmpty else { return }
        if part != .well {
            let cap = rect.insetBy(dx: rect.width * 0.16, dy: rect.height * 0.16)
            chunky(ctx, UIBezierPath(ovalIn: cap), cap, p, lineWidth: 2.2)
            let dish = cap.insetBy(dx: cap.width * 0.22, dy: cap.height * 0.22)
            Self.shade(p.fill, 0.9).withAlphaComponent(0.7).setFill()
            UIBezierPath(ovalIn: dish).fill()
        }
        guard part != .cap else { return }
        let well = UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1))
        ctx.saveGState()
        well.addClip()
        Self.linear(ctx, colors: [Self.mix(p.outline, p.bottom, 0.55), Self.mix(p.outline, p.bottom, 0.3)],
                    from: CGPoint(x: 0, y: rect.minY), to: CGPoint(x: 0, y: rect.maxY))
        ctx.restoreGState()
        well.lineWidth = 2
        p.outline.setStroke()
        well.stroke()
    }

    private func drawChunkyKey(_ ctx: CGContext, _ rect: CGRect, letter: String, _ p: DSPalette) {
        guard !rect.isEmpty else { return }
        chunky(ctx, UIBezierPath(ovalIn: rect.insetBy(dx: 1.5, dy: 1.5)), rect, p)
        drawText(letter, in: rect, size: rect.width * 0.44, color: p.ink, weight: .medium,
                 shadow: (p.outline.withAlphaComponent(0.55), CGSize(width: 0, height: 1)))
    }
}
