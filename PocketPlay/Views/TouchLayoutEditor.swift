// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Edit Layout: drag the on-screen controls to move them, drag a control's
/// corner handle to resize it, and set how solid they're drawn. Controls snap
/// to the middle of the display, the game screen, each other and the edges,
/// with a guide line showing what they lined up with. Each console keeps its
/// own layout for each shape of display (portrait, landscape, full screen).
///
/// A dragged control follows the finger exactly: drags are measured in the
/// editor's own space, not the moving control's, so the control never runs
/// ahead of or behind the finger. The panel sits in the free space with the
/// fewest controls under it, can be dragged by its handle, and folds down
/// to a small bar.
struct TouchLayoutEditor: View {
    /// The space drags are measured in.
    static let space = "TouchLayoutEditor"

    /// The layout the game would use with no changes.
    let defaultLayout: SkinLayout
    @Binding var custom: CustomTouchLayout
    let accent: Color
    let onCancel: () -> Void
    let onDone: () -> Void

    @State private var dragStart: [TouchControl: CGRect] = [:]
    @State private var guides: [TouchSnap.Guide] = []
    @State private var confirmReset = false
    /// Where the panel was put by dragging it (its centre), and the drag under way.
    @State private var panelCentre: CGPoint?
    @State private var panelDrag: CGSize = .zero
    @State private var panelFolded = false
    @State private var panelSize = CGSize(width: 300, height: 190)
    /// The panel's place, worked out when editing starts and kept while
    /// controls move, so it doesn't hop about under the finger.
    @State private var autoPanelCentre: CGPoint?

    private var layout: SkinLayout { defaultLayout.applying(custom) }

    var body: some View {
        ZStack(alignment: .topLeading) {
            // Dims the game so the controls' outlines stand out; swallows stray touches.
            Color.black.opacity(0.25)
                .contentShape(Rectangle())

            ForEach(guides, id: \.self) { guide in
                guideLine(guide)
            }

            ForEach(layout.controls) { control in
                handle(for: control, frame: layout[control])
            }

            panel
                .frame(width: panelFolded ? nil : min(defaultLayout.size.width - 32, 320))
                .fixedSize(horizontal: panelFolded, vertical: true)
                .background(GeometryReader { proxy in
                    Color.clear.preference(key: PanelSizeKey.self, value: proxy.size)
                })
                .position(currentPanelCentre)
        }
        .frame(width: defaultLayout.size.width, height: defaultLayout.size.height)
        .coordinateSpace(name: Self.space)
        .onPreferenceChange(PanelSizeKey.self) { size in
            guard size != panelSize else { return }
            panelSize = size
            // Place it again for its new size (first shown, or folded / unfolded).
            autoPanelCentre = Self.panelCentre(size: size, avoiding: layout)
        }
        .confirmationDialog("Put every control back where it started?", isPresented: $confirmReset,
                            titleVisibility: .visible) {
            Button("Reset Layout", role: .destructive) {
                withAnimation(.easeOut(duration: 0.2)) { custom = CustomTouchLayout() }
            }
        }
    }

    // MARK: Controls

    private func handle(for control: TouchControl, frame: CGRect) -> some View {
        let moved = custom.frames[control.rawValue] != nil
        let shape = RoundedRectangle(cornerRadius: min(frame.width, frame.height) / 2 > 14 ? 12 : 6)
        return ZStack(alignment: .bottomTrailing) {
            shape
                .fill(accent.opacity(dragStart[control] != nil ? 0.35 : 0.18))
                .overlay(shape.strokeBorder(moved ? accent : Color.white.opacity(0.85),
                                            style: StrokeStyle(lineWidth: 2, dash: [6, 4])))
                .overlay(Text(control.title)
                    .font(.caption2.weight(.bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(Color.black.opacity(0.55), in: Capsule())
                    .fixedSize())
                .gesture(moveGesture(control))
            // Resize handle on the corner, kept big enough to grab.
            Circle()
                .fill(Color.white)
                .overlay(Circle().strokeBorder(accent, lineWidth: 2))
                .frame(width: 22, height: 22)
                .offset(x: 9, y: 9)
                .gesture(resizeGesture(control))
                .accessibilityLabel("Resize \(control.title)")
        }
        .frame(width: frame.width, height: frame.height)
        .position(x: frame.midX, y: frame.midY)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(control.title)
    }

    private func others(than control: TouchControl) -> [CGRect] {
        layout.controls.filter { $0 != control }.map { layout[$0] }
    }

    private func moveGesture(_ control: TouchControl) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let start = dragStart[control] ?? layout[control]
                if dragStart[control] == nil { dragStart[control] = start }
                let moved = start.offsetBy(dx: value.translation.width, dy: value.translation.height)
                let (snapped, found) = TouchSnap.snap(moved, others: others(than: control),
                                                     screen: layout.screen, bounds: layout.bounds)
                set(control, SkinLayout.clamp(snapped, to: layout.bounds))
                guides = found
            }
            .onEnded { _ in
                dragStart[control] = nil
                guides = []
            }
    }

    /// Resizes about the control's centre, keeping its shape.
    private func resizeGesture(_ control: TouchControl) -> some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                let start = dragStart[control] ?? layout[control]
                if dragStart[control] == nil { dragStart[control] = start }
                let grow = max(value.translation.width / max(start.width, 1),
                               value.translation.height / max(start.height, 1))
                let minScale = 28 / min(start.width, start.height)
                let maxScale = min(layout.bounds.width, layout.bounds.height) * 0.6 / max(start.width, start.height)
                let scale = min(max(1 + grow * 2, minScale), max(maxScale, minScale))
                let size = CGSize(width: start.width * scale, height: start.height * scale)
                let frame = CGRect(x: start.midX - size.width / 2, y: start.midY - size.height / 2,
                                   width: size.width, height: size.height)
                set(control, SkinLayout.clamp(frame, to: layout.bounds))
            }
            .onEnded { _ in dragStart[control] = nil }
    }

    private func set(_ control: TouchControl, _ frame: CGRect) {
        custom.frames[control.rawValue] = frame
    }

    private func guideLine(_ guide: TouchSnap.Guide) -> some View {
        Path { path in
            switch guide {
            case .vertical(let x):
                path.move(to: CGPoint(x: x, y: 0))
                path.addLine(to: CGPoint(x: x, y: layout.bounds.height))
            case .horizontal(let y):
                path.move(to: CGPoint(x: 0, y: y))
                path.addLine(to: CGPoint(x: layout.bounds.width, y: y))
            }
        }
        .stroke(Color.yellow.opacity(0.9), style: StrokeStyle(lineWidth: 1, dash: [4, 3]))
        .allowsHitTesting(false)
    }

    // MARK: Panel

    private var currentPanelCentre: CGPoint {
        let base = panelCentre ?? autoPanelCentre ?? Self.panelCentre(size: panelSize, avoiding: layout)
        let moved = CGPoint(x: base.x + panelDrag.width, y: base.y + panelDrag.height)
        return Self.keep(moved, size: panelSize, inside: layout.bounds)
    }

    /// The panel's centre: the spot (of a few natural ones) where it covers
    /// the least of the controls, preferring the game screen, then the middle.
    static func panelCentre(size: CGSize, avoiding layout: SkinLayout) -> CGPoint {
        let bounds = layout.bounds
        let margin: CGFloat = 12
        let half = CGSize(width: size.width / 2, height: size.height / 2)
        let xs = [bounds.midX, bounds.minX + margin + half.width, bounds.maxX - margin - half.width]
        var ys = [bounds.midY, bounds.minY + margin + 44 + half.height, bounds.maxY - margin - 24 - half.height]
        if !layout.screen.isEmpty { ys.insert(layout.screen.midY, at: 0) }
        let preferred = layout.screen.isEmpty ? CGPoint(x: bounds.midX, y: bounds.midY)
                                              : CGPoint(x: layout.screen.midX, y: layout.screen.midY)
        let controls = layout.controls.map { layout[$0].insetBy(dx: -6, dy: -6) }
        var best = keep(preferred, size: size, inside: bounds)
        var bestScore = CGFloat.infinity
        for y in ys {
            for x in xs {
                let centre = keep(CGPoint(x: x, y: y), size: size, inside: bounds)
                let rect = CGRect(x: centre.x - half.width, y: centre.y - half.height, width: size.width, height: size.height)
                let covered = controls.reduce(CGFloat(0)) { total, frame in
                    let overlap = frame.intersection(rect)
                    return total + (overlap.isNull ? 0 : overlap.width * overlap.height)
                }
                // Covering a control costs far more than being away from the preferred spot.
                let score = covered * 100 + hypot(centre.x - preferred.x, centre.y - preferred.y)
                if score < bestScore { bestScore = score; best = centre }
            }
        }
        return best
    }

    /// `centre` moved so a panel of `size` stays inside `area`.
    static func keep(_ centre: CGPoint, size: CGSize, inside area: CGRect) -> CGPoint {
        let halfW = min(size.width / 2, area.width / 2), halfH = min(size.height / 2, area.height / 2)
        return CGPoint(x: min(max(centre.x, area.minX + halfW), area.maxX - halfW),
                       y: min(max(centre.y, area.minY + halfH), area.maxY - halfH))
    }

    /// Drag the panel by its handle to put it anywhere.
    private var panelGesture: some Gesture {
        DragGesture(minimumDistance: 1, coordinateSpace: .named(Self.space))
            .onChanged { value in
                if panelCentre == nil { panelCentre = currentPanelCentre }
                panelDrag = value.translation
            }
            .onEnded { value in
                guard let start = panelCentre else { return }
                panelCentre = Self.keep(CGPoint(x: start.x + value.translation.width, y: start.y + value.translation.height),
                                        size: panelSize, inside: layout.bounds)
                panelDrag = .zero
            }
    }

    /// The grab handle and fold button along the panel's top.
    private var panelHandle: some View {
        HStack(spacing: 8) {
            Capsule()
                .fill(Color.secondary.opacity(0.6))
                .frame(width: 36, height: 5)
                .frame(maxWidth: panelFolded ? nil : .infinity)
            Button {
                // Folding or unfolding finds the panel a clear spot again for its new size.
                withAnimation(.easeOut(duration: 0.2)) {
                    panelFolded.toggle()
                    panelCentre = nil
                }
            } label: {
                Image(systemName: panelFolded ? "chevron.up" : "chevron.down")
                    .font(.footnote.weight(.bold))
                    .frame(width: 30, height: 30)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(panelFolded ? "Show the layout panel" : "Fold the layout panel away")
        }
        .contentShape(Rectangle())
        .gesture(panelGesture)
        .accessibilityHint("Drag to move the panel")
    }

    @ViewBuilder
    private var panel: some View {
        if panelFolded {
            HStack(spacing: 10) {
                panelHandle
                Text("Edit Layout").font(.subheadline.weight(.semibold))
                Button(action: onDone) {
                    Text("Done").font(.subheadline.weight(.bold))
                        .padding(.horizontal, 12).padding(.vertical, 5)
                        .background(accent, in: Capsule())
                        .foregroundStyle(.white)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 12).padding(.vertical, 6)
            .background(Capsule().fill(.regularMaterial))
            .environment(\.colorScheme, .dark)
        } else {
            fullPanel
        }
    }

    private var fullPanel: some View {
        VStack(spacing: 12) {
            panelHandle
                .padding(.top, -6)
            Text("Edit Layout")
                .font(.headline)
            Text("Drag a control to move it, or its corner dot to resize it.")
                .font(.footnote)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
            HStack(spacing: 10) {
                Image(systemName: "circle.dotted").foregroundStyle(.secondary)
                Slider(value: $custom.opacity, in: CustomTouchLayout.opacityRange)
                    .tint(accent)
                    .accessibilityLabel("Control opacity")
                    .accessibilityValue("\(Int(custom.opacity * 100)) percent")
                Image(systemName: "circle.fill").foregroundStyle(.secondary)
            }
            HStack {
                Button("Reset", role: .destructive) { confirmReset = true }
                    .foregroundStyle(custom.isEmpty ? Color.secondary : Color.red)
                    .disabled(custom.isEmpty)
                Spacer()
                Button("Cancel", action: onCancel)
                Button(action: onDone) {
                    Text("Done").font(.headline)
                        .padding(.horizontal, 16).padding(.vertical, 6)
                        .background(accent, in: Capsule())
                        .foregroundStyle(.white)
                }
            }
            .buttonStyle(.plain)
            .font(.subheadline.weight(.semibold))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.regularMaterial))
        .environment(\.colorScheme, .dark)
    }
}

private struct PanelSizeKey: PreferenceKey {
    static var defaultValue = CGSize.zero
    static func reduce(value: inout CGSize, nextValue: () -> CGSize) {
        let next = nextValue()
        if next != .zero { value = next }
    }
}
