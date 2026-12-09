// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The library's page dots: a grid for All, a star for Favorites, and a
/// small outline of each console for its page. The page on screen is filled
/// in. Tapping one goes to that page.
struct LibraryPageDots: View {
    let pages: [LibraryPage]
    @Binding var selection: LibraryPage

    var body: some View {
        HStack(spacing: 14) {
            ForEach(pages, id: \.self) { page in
                let selected = page == selection
                Button {
                    selection = page
                } label: {
                    PageMark(page: page, selected: selected)
                        .frame(width: 18, height: 18)
                        .foregroundStyle(selected ? Color.primary : Color.secondary.opacity(0.7))
                        .contentShape(Rectangle().inset(by: -6))
                }
                .buttonStyle(.plain)
                .accessibilityLabel(page.title)
                .accessibilityAddTraits(selected ? [.isSelected] : [])
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 8)
        .background(.regularMaterial, in: Capsule())
        .accessibilityElement(children: .contain)
        .accessibilityLabel("Library pages")
    }
}

private struct PageMark: View {
    let page: LibraryPage
    let selected: Bool

    var body: some View {
        switch page {
        case .recent:
            Image(systemName: selected ? "square.grid.2x2.fill" : "square.grid.2x2").font(.system(size: 14, weight: .semibold))
        case .favorites:
            Image(systemName: selected ? "star.fill" : "star").font(.system(size: 14, weight: .semibold))
        case .console(let platform):
            ZStack {
                ConsoleOutline(platform: platform, part: .body)
                    .fill(selected ? AnyShapeStyle(.foreground) : AnyShapeStyle(.clear))
                ConsoleOutline(platform: platform, part: .body)
                    .stroke(.foreground, style: StrokeStyle(lineWidth: 1.4, lineJoin: .round))
                // The screens, cut out of a filled body or drawn in an empty one.
                ConsoleOutline(platform: platform, part: .screens)
                    .fill(selected ? AnyShapeStyle(Color(uiColor: .systemBackground)) : AnyShapeStyle(.foreground.opacity(0.8)))
            }
        }
    }
}

/// A plain outline of a console, drawn to fit a square: no logos, just its
/// shape, its screens, and a tiny d-pad and buttons (the SNES: the console itself,
/// with its cartridge slot and switches).
struct ConsoleOutline: Shape {
    enum Part { case body, screens }
    let platform: GamePlatform
    let part: Part

    func path(in rect: CGRect) -> Path {
        let s = min(rect.width, rect.height)
        let o = CGPoint(x: rect.midX - s / 2, y: rect.midY - s / 2)
        func r(_ x: CGFloat, _ y: CGFloat, _ w: CGFloat, _ h: CGFloat) -> CGRect {
            CGRect(x: o.x + x * s, y: o.y + y * s, width: w * s, height: h * s)
        }
        var path = Path()
        // A tiny d-pad (a plus) centred at (x, y), `size` across.
        func dpad(_ x: CGFloat, _ y: CGFloat, _ size: CGFloat) {
            let bar = size * 0.36
            path.addRect(r(x - size / 2, y - bar / 2, size, bar))
            path.addRect(r(x - bar / 2, y - size / 2, bar, size))
        }
        // Two round face buttons, `d` across.
        func buttons(_ x1: CGFloat, _ y1: CGFloat, _ x2: CGFloat, _ y2: CGFloat, _ d: CGFloat) {
            path.addEllipse(in: r(x1 - d / 2, y1 - d / 2, d, d))
            path.addEllipse(in: r(x2 - d / 2, y2 - d / 2, d, d))
        }
        switch (platform, part) {
        case (.gb, .body):
            // Upright, with the one big rounded corner at the bottom right.
            path.addPath(Self.roundedRect(r(0.2, 0.02, 0.6, 0.96), topLeft: 0.06 * s, topRight: 0.06 * s,
                                          bottomRight: 0.22 * s, bottomLeft: 0.06 * s))
        case (.gb, .screens):
            path.addRect(r(0.3, 0.12, 0.4, 0.34))
            dpad(0.35, 0.68, 0.16)
            buttons(0.6, 0.7, 0.68, 0.62, 0.09)
        case (.gbc, .body):
            // Smaller and rounder at the bottom.
            path.addPath(Self.roundedRect(r(0.23, 0.06, 0.54, 0.9), topLeft: 0.08 * s, topRight: 0.08 * s,
                                          bottomRight: 0.2 * s, bottomLeft: 0.2 * s))
        case (.gbc, .screens):
            path.addRect(r(0.32, 0.15, 0.36, 0.3))
            dpad(0.38, 0.64, 0.15)
            buttons(0.59, 0.66, 0.66, 0.59, 0.08)
        case (.gba, .body):
            // Wide, with rounded ends.
            path.addRoundedRect(in: r(0.0, 0.24, 1.0, 0.52), cornerSize: CGSize(width: 0.2 * s, height: 0.22 * s))
        case (.gba, .screens):
            path.addRect(r(0.3, 0.33, 0.4, 0.3))
            dpad(0.15, 0.48, 0.15)
            buttons(0.8, 0.53, 0.89, 0.45, 0.08)
        case (.snes, .body):
            // The console seen from the front and a little above: a low wide box
            // with the cartridge deck raised in the middle.
            path.addRoundedRect(in: r(0.02, 0.38, 0.96, 0.4), cornerSize: CGSize(width: 0.1 * s, height: 0.1 * s))
            path.addRoundedRect(in: r(0.2, 0.24, 0.6, 0.2), cornerSize: CGSize(width: 0.06 * s, height: 0.06 * s))
        case (.snes, .screens):
            // The cartridge slot, the power and reset sliders, and the eject button.
            path.addRect(r(0.32, 0.29, 0.36, 0.06))
            path.addRoundedRect(in: r(0.12, 0.5, 0.14, 0.08), cornerSize: CGSize(width: 0.02 * s, height: 0.02 * s))
            path.addRoundedRect(in: r(0.74, 0.5, 0.14, 0.08), cornerSize: CGSize(width: 0.02 * s, height: 0.02 * s))
            path.addEllipse(in: r(0.45, 0.52, 0.1, 0.1))
        case (.nds, .body):
            // Open, two halves of the same size.
            path.addRoundedRect(in: r(0.08, 0.04, 0.84, 0.44), cornerSize: CGSize(width: 0.08 * s, height: 0.08 * s))
            path.addRoundedRect(in: r(0.08, 0.52, 0.84, 0.44), cornerSize: CGSize(width: 0.08 * s, height: 0.08 * s))
        case (.nds, .screens):
            path.addRect(r(0.3, 0.12, 0.4, 0.28))
            path.addRect(r(0.3, 0.6, 0.4, 0.28))
            dpad(0.19, 0.72, 0.13)
            buttons(0.78, 0.76, 0.85, 0.69, 0.07)
        case (.n3ds, .body):
            path.addRoundedRect(in: r(0.04, 0.04, 0.92, 0.44), cornerSize: CGSize(width: 0.08 * s, height: 0.08 * s))
            path.addRoundedRect(in: r(0.04, 0.52, 0.92, 0.44), cornerSize: CGSize(width: 0.08 * s, height: 0.08 * s))
        case (.n3ds, .screens):
            // A wide screen above a narrower one, the circle pad above the d-pad.
            path.addRect(r(0.16, 0.11, 0.68, 0.3))
            path.addRect(r(0.3, 0.6, 0.4, 0.28))
            path.addEllipse(in: r(0.1, 0.57, 0.13, 0.13))
            dpad(0.165, 0.83, 0.12)
            buttons(0.8, 0.7, 0.87, 0.63, 0.07)
        }
        return path
    }

    /// A rectangle with its own radius at each corner (iOS 16 has no built-in one).
    static func roundedRect(_ rect: CGRect, topLeft: CGFloat, topRight: CGFloat,
                            bottomRight: CGFloat, bottomLeft: CGFloat) -> Path {
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + topLeft, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - topRight, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - topRight, y: rect.minY + topRight), radius: topRight,
                 startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - bottomRight))
        p.addArc(center: CGPoint(x: rect.maxX - bottomRight, y: rect.maxY - bottomRight), radius: bottomRight,
                 startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bottomLeft, y: rect.maxY - bottomLeft), radius: bottomLeft,
                 startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + topLeft))
        p.addArc(center: CGPoint(x: rect.minX + topLeft, y: rect.minY + topLeft), radius: topLeft,
                 startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}
