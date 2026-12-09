// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UIKit

/// Body colours for the controller skins. One choice applies to every console;
/// the shape still follows the game (original, colour or advance model).
enum SkinColor: String, CaseIterable, Identifiable {
    case classic, cherry, lime, lagoon, sunflower, smoke, midnight, snow, coral, blossom, ocean

    static let storageKey = "skinColor"
    static var current: SkinColor {
        SkinColor(rawValue: UserDefaults.standard.string(forKey: storageKey) ?? "") ?? .classic
    }

    var id: String { rawValue }

    var title: String {
        switch self {
        case .classic: return "Classic"
        case .cherry: return "Cherry"
        case .lime: return "Lime"
        case .lagoon: return "Lagoon"
        case .sunflower: return "Sunflower"
        case .smoke: return "Clear Smoke"
        case .midnight: return "Midnight"
        case .snow: return "Snow"
        case .coral: return "Coral"
        case .blossom: return "Blossom"
        case .ocean: return "Ocean"
        }
    }

    /// Top and bottom of the body gradient, or nil for each console's own colour.
    var body: (top: UIColor, bottom: UIColor)? {
        func rgb(_ r: CGFloat, _ g: CGFloat, _ b: CGFloat) -> UIColor { UIColor(red: r, green: g, blue: b, alpha: 1) }
        switch self {
        case .classic: return nil
        case .cherry: return (rgb(0.80, 0.13, 0.20), rgb(0.62, 0.07, 0.14))
        case .lime: return (rgb(0.62, 0.82, 0.22), rgb(0.47, 0.68, 0.13))
        case .lagoon: return (rgb(0.16, 0.66, 0.64), rgb(0.08, 0.50, 0.50))
        case .sunflower: return (rgb(0.98, 0.80, 0.20), rgb(0.92, 0.66, 0.10))
        case .smoke: return (rgb(0.42, 0.42, 0.46), rgb(0.24, 0.24, 0.28))
        case .midnight: return (rgb(0.14, 0.14, 0.17), rgb(0.07, 0.07, 0.09))
        case .snow: return (rgb(0.96, 0.96, 0.95), rgb(0.86, 0.86, 0.85))
        case .coral: return (rgb(0.98, 0.50, 0.42), rgb(0.88, 0.36, 0.30))
        case .blossom: return (rgb(0.97, 0.77, 0.82), rgb(0.90, 0.64, 0.71))
        case .ocean: return (rgb(0.17, 0.38, 0.78), rgb(0.10, 0.26, 0.60))
        }
    }

    /// The swatch shown in Settings.
    var swatch: Color {
        if let body { return Color(body.top) }
        return Color(SkinStyle(platform: .gb).bodyTop)
    }
}

extension SkinStyle {
    init(platform: GamePlatform, color: SkinColor) {
        self.init(platform: platform)
        guard let body = color.body else { return }
        bodyTop = body.top
        bodyBottom = body.bottom
        let bodyLuma = Self.luma(body.top)
        let lightBody = bodyLuma > 0.55

        // Printing and speaker: dark on light bodies, light on dark ones.
        label = lightBody ? UIColor(white: 0.12, alpha: 0.82) : UIColor(white: 1, alpha: 0.8)
        speaker = Self.scale(body.bottom, by: lightBody ? 0.62 : 0.55)
        if color == .smoke {
            // A see-through look: lighter speaker holes show the "inside".
            speaker = UIColor(white: 0.12, alpha: 1)
        }
        // A and B keep the console's colour unless it would vanish into the body.
        if abs(Self.luma(key) - bodyLuma) < 0.18 || Self.hueClose(key, body.top) {
            key = lightBody ? UIColor(white: 0.22, alpha: 1) : UIColor(white: 0.86, alpha: 1)
        }
        keyText = Self.luma(key) < 0.5 ? UIColor(white: 1, alpha: 0.88) : UIColor(white: 0.15, alpha: 0.9)
        // Keep the d-pad and pills visible on very dark bodies.
        if bodyLuma < 0.15 {
            dpad = UIColor(white: 0.30, alpha: 1)
            pill = UIColor(white: 0.34, alpha: 1)
            if kind != .advance { shoulder = pill }
        }
        // The original model's stripes pick up the body's tone.
        stripeTop = lightBody ? Self.scale(body.bottom, by: 0.55) : Self.scale(body.top, by: 1.35)
        stripeBottom = lightBody ? UIColor(white: 0.25, alpha: 1) : UIColor(white: 0.85, alpha: 1)
        // Menus use the body colour, unless it's too pale or dark to read.
        accentOverride = (0.2...0.75).contains(bodyLuma) ? body.top : nil
    }

    static func luma(_ color: UIColor) -> CGFloat {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return 0.299 * r + 0.587 * g + 0.114 * b
    }

    private static func scale(_ color: UIColor, by factor: CGFloat) -> UIColor {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        return UIColor(red: min(r * factor, 1), green: min(g * factor, 1), blue: min(b * factor, 1), alpha: a)
    }

    /// Similar hue and saturation, e.g. a magenta key on a red body.
    private static func hueClose(_ a: UIColor, _ b: UIColor) -> Bool {
        var h1: CGFloat = 0, s1: CGFloat = 0, v1: CGFloat = 0, h2: CGFloat = 0, s2: CGFloat = 0, v2: CGFloat = 0, x: CGFloat = 0
        a.getHue(&h1, saturation: &s1, brightness: &v1, alpha: &x)
        b.getHue(&h2, saturation: &s2, brightness: &v2, alpha: &x)
        guard s1 > 0.3, s2 > 0.3 else { return false }
        let d = abs(h1 - h2)
        return min(d, 1 - d) < 0.09
    }
}

// MARK: - Settings

struct SkinsView: View {
    @AppStorage(SkinColor.storageKey) private var selection: String = SkinColor.classic.rawValue
    @State private var platform: GamePlatform = .gb
    /// The width the foldable's previews have, measured once laid out.
    @State private var previewWidth: CGFloat = 0
    /// This device's shapes, worked out again whenever the window may have changed: on
    /// coming back to the app (iOS lays the window out in other orientations for its
    /// app-switcher snapshots while away), on rotating and on folding or unfolding.
    @State private var device = PreviewDevice.current
    /// Bumped to rebuild the previews from scratch, measuring their width afresh.
    @State private var layoutPass = 0
    @Environment(\.scenePhase) private var scenePhase
    #if SHOW_DEV_TOOLS
    @AppStorage(DevSettings.showAllPreviewsKey) private var showAllPreviews = false
    #endif

    @AppStorage(FullScreenSetting.key) private var fullScreenLandscape = false

    private var color: SkinColor { SkinColor(rawValue: selection) ?? .classic }

    var body: some View {
        Form {
            Section {
                Picker("Console", selection: $platform) {
                    ForEach(GamePlatform.allCases, id: \.self) { platform in
                        Text(platform.displayName).tag(platform)
                    }
                }
                .pickerStyle(.segmented)
                previews
                    .id(layoutPass)
                    .padding(.vertical, 6)
            } footer: {
                Text("The shape follows the game you're playing; the colour applies to all of them.")
            }

            #if SHOW_DEV_TOOLS
            if showAllPreviews {
                Section("All Devices (Developer)") {
                    AllDevicePreviews(platform: platform, color: color, width: measuredWidth)
                        .id(layoutPass)
                        .padding(.vertical, 6)
                }
            }
            #endif

            Section {
                Toggle("Full-Screen Landscape", isOn: $fullScreenLandscape)
            } footer: {
                Text("Held sideways, the game fills the screen and see-through buttons float over it. Upright is unchanged.")
            }

            Section("Colour") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 5), spacing: 14) {
                    ForEach(SkinColor.allCases) { option in
                        Button {
                            selection = option.rawValue
                        } label: {
                            VStack(spacing: 6) {
                                Circle()
                                    .fill(option.swatch.gradient)
                                    .overlay(Circle().strokeBorder(.black.opacity(0.15)))
                                    .overlay(Circle().strokeBorder(Color.accentColor, lineWidth: option == color ? 3 : 0)
                                        .padding(-5))
                                    .frame(width: 40, height: 40)
                                Text(option.title)
                                    .font(.caption2)
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.7)
                                    .foregroundStyle(.primary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(option.title)
                        .accessibilityAddTraits(option == color ? .isSelected : [])
                    }
                }
                .padding(.vertical, 6)
            }
        }
        .navigationTitle("Skins")
        .onChange(of: scenePhase) { phase in
            if phase == .active { refreshPreviews() }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIDevice.orientationDidChangeNotification)) { _ in
            refreshPreviews()
        }
        .background(GeometryReader { geo in
            // The whole screen's size: changes on rotating, folding and unfolding.
            Color.clear.onChange(of: geo.size) { _ in refreshPreviews() }
        })
    }

    private func refreshPreviews() {
        device = PreviewDevice.current
        layoutPass += 1
    }

    /// A phone's two previews side by side: 220 and 100 pt tall, scaled down together until
    /// the row (their widths plus the gap) fits `width`.
    static func phoneRowHeights(width: CGFloat, device: PreviewDevice) -> (portrait: CGFloat, landscape: CGFloat) {
        let p = device.portrait.size, l = device.landscape.size
        let full = 220 * p.width / p.height + 100 * l.width / l.height
        let scale = min(1, max(width - 12, 60) / full)
        return (220 * scale, 100 * scale)
    }

    /// The foldable's preview heights for a row `width` wide: each pair (portrait, then
    /// landscape) shares a row, so their widths plus the gap fill it, never more.
    static func foldableRowHeights(width: CGFloat) -> (portrait: CGFloat, landscape: CGFloat) {
        let width = max(width, 100)
        return (min(200, (width - 12) / (466.0 / 678.0 + 669.0 / 951.0)),
                min(160, (width - 12) / (678.0 / 466.0 + 951.0 / 669.0)))
    }

    /// This device's shapes: closed, open and open landscape on the foldable;
    /// portrait and landscape on other iPhones.
    /// The previews' row width, or a phone's until it has been measured.
    private var measuredWidth: CGFloat { previewWidth > 0 ? previewWidth : 300 }

    /// The previews, sized from the width the list row offers. A GeometryReader always
    /// takes exactly that width, whatever is inside it, so the previews can never widen the
    /// row they are measured from: measuring their own size let a wide moment (iOS lays the
    /// window out sideways for its snapshot while the app is away) stick, the bigger
    /// previews holding the row wide after coming back.
    private var previews: some View {
        GeometryReader { geo in
            previewRows(width: geo.size.width)
                .frame(width: geo.size.width)
                .onAppear { previewWidth = geo.size.width }
                .onChange(of: geo.size.width) { previewWidth = $0 }
        }
        .frame(height: Self.previewsHeight(width: measuredWidth, device: device))
    }

    /// The caption under each preview: its height and the space above it.
    static let captionHeight: CGFloat = 16, captionGap: CGFloat = 4

    /// How tall the previews are at `width`: the row's height is set from it, since a
    /// GeometryReader has no height of its own.
    static func previewsHeight(width: CGFloat, device: PreviewDevice) -> CGFloat {
        let caption = captionHeight + captionGap
        if device.isFoldable {
            let (portrait, landscape) = foldableRowHeights(width: width)
            return portrait + caption + 12 + landscape + caption
        }
        let (portrait, landscape) = phoneRowHeights(width: width, device: device)
        return max(portrait, landscape) + caption
    }

    @ViewBuilder private func previewRows(width: CGFloat) -> some View {
        if device.isFoldable {
            // Sized to the width there is, so nothing is cut off on the narrow closed screen.
            let (portrait, landscape) = Self.foldableRowHeights(width: width)
            VStack(spacing: 12) {
                HStack(alignment: .bottom, spacing: 12) {
                    captioned("Closed") { SkinPreview(platform: platform, color: color, shape: .foldableClosed, height: portrait) }
                    captioned("Open") { SkinPreview(platform: platform, color: color, shape: .foldableOpen, height: portrait) }
                }
                HStack(alignment: .bottom, spacing: 12) {
                    captioned("Closed, Landscape") { SkinPreview(platform: platform, color: color, shape: .foldableClosedLandscape, height: landscape) }
                    captioned("Open, Landscape") { SkinPreview(platform: platform, color: color, shape: .foldableOpenLandscape, height: landscape) }
                }
            }
        } else {
            // The largest size whose row fits the width there is, worked out from that width.
            let (portrait, landscape) = Self.phoneRowHeights(width: width, device: device)
            HStack(alignment: .center, spacing: 12) {
                captioned("Portrait") { SkinPreview(platform: platform, color: color, shape: device.portrait, height: portrait) }
                captioned("Landscape") { SkinPreview(platform: platform, color: color, shape: device.landscape, height: landscape) }
            }
        }
    }

    private func captioned<Content: View>(_ title: String, @ViewBuilder _ content: () -> Content) -> some View {
        VStack(spacing: Self.captionGap) {
            content()
            Text(title).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                .frame(height: Self.captionHeight)
        }
    }
}

/// A screen shape to preview: its size in points and the safe-area insets the game would get.
struct PreviewShape {
    let size: CGSize
    let insets: UIEdgeInsets
    /// The display's corner rounding, for the preview's outline.
    var cornerRadius: CGFloat = SkinLayout.foldableDisplayCornerRadius
    /// Left corners, where they differ (the folded foldable's hinge side is nearly square).
    var leftCornerRadius: CGFloat? = nil
    /// Bottom corners, where they differ (the folded foldable on its side).
    var bottomCornerRadius: CGFloat? = nil

    /// Top-left, top-right, bottom-right, bottom-left corner rounding.
    var corners: (CGFloat, CGFloat, CGFloat, CGFloat) {
        if let leftCornerRadius { return (leftCornerRadius, cornerRadius, cornerRadius, leftCornerRadius) }
        if let bottomCornerRadius { return (cornerRadius, cornerRadius, bottomCornerRadius, bottomCornerRadius) }
        return (cornerRadius, cornerRadius, cornerRadius, cornerRadius)
    }

    // The foldable's two displays, measured in its simulator. Closed, the front camera
    // sits in a corner on the far side from the hinge: iOS keeps 84 pt clear along that
    // edge and 34 pt along the bottom for the home indicator.
    static let foldableClosed = PreviewShape(size: CGSize(width: 466, height: 678),
                                             insets: UIEdgeInsets(top: 0, left: 0, bottom: 34, right: 84),
                                             leftCornerRadius: 10)
    static let foldableClosedLandscape = PreviewShape(size: CGSize(width: 678, height: 466),
                                                      insets: UIEdgeInsets(top: 0, left: 84, bottom: 34, right: 0),
                                                      bottomCornerRadius: 10)
    static let foldableOpen = PreviewShape(size: CGSize(width: 669, height: 951),
                                           insets: UIEdgeInsets(top: 20, left: 0, bottom: 16, right: 0))
    static let foldableOpenLandscape = PreviewShape(size: CGSize(width: 951, height: 669),
                                                    insets: UIEdgeInsets(top: 0, left: 20, bottom: 16, right: 20))
}

/// Works out what this device is from its screen, for the Skins previews.
struct PreviewDevice {
    let portrait: PreviewShape
    let landscape: PreviewShape
    /// Foldables are far wider for their height than other iPhones, folded or open.
    let isFoldable: Bool

    @MainActor static var current: PreviewDevice {
        let scene = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first { $0.activationState == .foregroundActive } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first
        let window = scene?.windows.first { $0.isKeyWindow } ?? scene?.windows.first
        // The window's own size and insets, read together, so they always agree on which
        // way up it is (the screen's orientation can lag behind while iOS lays the window
        // out sideways for a snapshot).
        let bounds = window?.bounds.size ?? scene?.screen.bounds.size ?? CGSize(width: 393, height: 852)
        let safe = window?.safeAreaInsets ?? UIEdgeInsets(top: 59, left: 0, bottom: 34, right: 0)
        return make(window: bounds, safe: safe)
    }

    /// This device's shapes from its window's size and safe area, the same whichever way
    /// up the window is.
    static func make(window bounds: CGSize, safe: UIEdgeInsets) -> PreviewDevice {
        let short = min(bounds.width, bounds.height), long = max(bounds.width, bounds.height)
        // This phone's insets in each orientation, worked out from the current one:
        // the notch/island side moves to the left and right in landscape, and the
        // home indicator strip is 34 pt upright and 21 pt sideways on Face ID iPhones.
        let edge = max(safe.top, safe.left, safe.right)
        let landscapeNow = bounds.width > bounds.height
        let homePortrait: CGFloat = landscapeNow ? (safe.bottom > 0 ? 34 : 0) : safe.bottom
        let homeLandscape: CGFloat = landscapeNow ? safe.bottom : (safe.bottom > 0 ? 21 : 0)
        // Rounded corners scale with the screen (about 55 pt on a 393 pt-wide iPhone);
        // there's no public API for the exact value.
        let radius = safe.bottom > 0 ? (55 * short / 393).rounded() : 0
        return PreviewDevice(
            portrait: PreviewShape(size: CGSize(width: short, height: long),
                                   insets: UIEdgeInsets(top: edge, left: 0, bottom: homePortrait, right: 0),
                                   cornerRadius: radius),
            landscape: PreviewShape(size: CGSize(width: long, height: short),
                                    insets: UIEdgeInsets(top: 0, left: edge, bottom: homeLandscape, right: edge),
                                    cornerRadius: radius),
            isFoldable: short >= 440 && short / long > 0.6)
    }
}

/// A scaled-down render of the real game skin, with a stand-in picture where the game goes.
struct SkinPreview: View {
    let platform: GamePlatform
    let color: SkinColor
    let shape: PreviewShape
    /// Height to draw at, in points.
    let height: CGFloat

    @Environment(\.displayScale) private var displayScale
    @AppStorage(FullScreenSetting.key) private var fullScreen = false

    static func render(layout: SkinLayout, style: SkinStyle, size: CGSize, scale: CGFloat) -> UIImage {
        let view = SkinView(style: style)
        view.frame = CGRect(origin: .zero, size: size)
        view.layout = layout
        let format = UIGraphicsImageRendererFormat()
        format.scale = max(scale, 0.5)
        format.opaque = false
        return UIGraphicsImageRenderer(size: size, format: format).image { _ in view.draw(view.bounds); view.drawCircleCapAtRest() }
    }

    var body: some View {
        let layout = SkinLayout(size: shape.size, insets: shape.insets, platform: platform, fullScreen: fullScreen)
        let scale = height / shape.size.height
        ZStack(alignment: .topLeading) {
            ScreenPlaceholder(platform: platform)
                .frame(width: layout.screen.width, height: layout.screen.height)
                .offset(x: layout.screen.minX, y: layout.screen.minY)
            // Drawn to a picture rather than embedded as a live UIKit view, so the
            // rounded display outline below really clips it, as the glass would.
            Image(uiImage: Self.render(layout: layout, style: SkinStyle(platform: platform, color: color),
                                       size: shape.size, scale: scale * displayScale))
                .resizable()
                .frame(width: shape.size.width, height: shape.size.height)
        }
        .frame(width: shape.size.width, height: shape.size.height, alignment: .topLeading)
        .allowsHitTesting(false)
        .scaleEffect(scale, anchor: .topLeading)
        .frame(width: shape.size.width * scale, height: height, alignment: .topLeading)
        .clipShape(DisplayOutline(corners: shape.corners, scale: scale))
        .overlay(DisplayOutline(corners: shape.corners, scale: scale)
            .stroke(Color.primary.opacity(0.55), lineWidth: 1.5))
        .accessibilityHidden(true)
    }
}

/// A display's outline, with its own rounding on the left and right corners.
struct DisplayOutline: Shape {
    /// Top-left, top-right, bottom-right, bottom-left, before scaling.
    let corners: (CGFloat, CGFloat, CGFloat, CGFloat)
    let scale: CGFloat

    func path(in rect: CGRect) -> Path {
        let limit = min(rect.width, rect.height) / 2
        let tl = min(corners.0 * scale, limit), tr = min(corners.1 * scale, limit)
        let br = min(corners.2 * scale, limit), bl = min(corners.3 * scale, limit)
        var p = Path()
        p.move(to: CGPoint(x: rect.minX + tl, y: rect.minY))
        p.addLine(to: CGPoint(x: rect.maxX - tr, y: rect.minY))
        p.addArc(center: CGPoint(x: rect.maxX - tr, y: rect.minY + tr), radius: tr, startAngle: .degrees(-90), endAngle: .degrees(0), clockwise: false)
        p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY - br))
        p.addArc(center: CGPoint(x: rect.maxX - br, y: rect.maxY - br), radius: br, startAngle: .degrees(0), endAngle: .degrees(90), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX + bl, y: rect.maxY))
        p.addArc(center: CGPoint(x: rect.minX + bl, y: rect.maxY - bl), radius: bl, startAngle: .degrees(90), endAngle: .degrees(180), clockwise: false)
        p.addLine(to: CGPoint(x: rect.minX, y: rect.minY + tl))
        p.addArc(center: CGPoint(x: rect.minX + tl, y: rect.minY + tl), radius: tl, startAngle: .degrees(180), endAngle: .degrees(270), clockwise: false)
        p.closeSubpath()
        return p
    }
}

/// A simple made-up scene for the preview screens: hills, a sun and a path, in the console's palette.
private struct ScreenPlaceholder: View {
    let platform: GamePlatform

    var body: some View {
        let green = platform == .gb
        let sky = green ? Color(red: 0.61, green: 0.73, blue: 0.06) : Color(red: 0.55, green: 0.78, blue: 0.98)
        let hill = green ? Color(red: 0.19, green: 0.38, blue: 0.19) : Color(red: 0.30, green: 0.66, blue: 0.32)
        let far = green ? Color(red: 0.55, green: 0.67, blue: 0.06) : Color(red: 0.52, green: 0.80, blue: 0.50)
        let sun = green ? Color(red: 0.06, green: 0.22, blue: 0.06) : Color(red: 1.0, green: 0.85, blue: 0.30)
        GeometryReader { geo in
            let w = geo.size.width, h = geo.size.height
            ZStack(alignment: .topLeading) {
                sky
                Circle().fill(sun).frame(width: h * 0.18).offset(x: w * 0.72, y: h * 0.12)
                Ellipse().fill(far).frame(width: w * 1.1, height: h * 0.7).offset(x: -w * 0.35, y: h * 0.5)
                Ellipse().fill(hill).frame(width: w * 1.2, height: h * 0.6).offset(x: w * 0.15, y: h * 0.62)
                Rectangle().fill(hill.opacity(0.85)).frame(width: w, height: h * 0.12).offset(y: h * 0.88)
            }
        }
        .clipped()
    }
}
