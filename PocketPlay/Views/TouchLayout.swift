// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import CoreGraphics
import Foundation

/// An on-screen control the player can move and resize.
enum TouchControl: String, CaseIterable, Identifiable {
    case dpad, a, b, x, y, ab, select, start, l, r, menu, home

    var id: String { rawValue }

    var title: String {
        switch self {
        case .dpad: return "D-Pad"
        case .a: return "A"
        case .b: return "B"
        case .x: return "X"
        case .y: return "Y"
        case .ab: return "A+B"
        case .select: return "Select"
        case .start: return "Start"
        case .l: return "L"
        case .r: return "R"
        case .menu: return "Menu"
        case .home: return "Home"
        }
    }
}

extension SkinLayout {
    /// The frame of one control. An empty frame means the layout doesn't have it.
    subscript(control: TouchControl) -> CGRect {
        get {
            switch control {
            case .dpad: return dpad
            case .a: return a
            case .b: return b
            case .x: return hasFaceDiamond ? x : .zero
            case .y: return hasFaceDiamond ? y : .zero
            case .ab: return ab
            case .select: return select
            case .start: return start
            case .l: return hasShoulders ? l : .zero
            case .r: return hasShoulders ? r : .zero
            case .menu: return menu
            case .home: return home
            }
        }
        set {
            switch control {
            case .dpad: dpad = newValue
            case .a: a = newValue
            case .b: b = newValue
            case .x: x = newValue
            case .y: y = newValue
            case .ab: ab = newValue
            case .select: select = newValue
            case .start: start = newValue
            case .l: l = newValue
            case .r: r = newValue
            case .menu: menu = newValue
            case .home: home = newValue
            }
        }
    }

    /// The controls this layout shows.
    var controls: [TouchControl] { TouchControl.allCases.filter { !self[$0].isEmpty } }

    /// Names this arrangement: its shape and size. Each one keeps its own custom layout.
    var layoutID: String {
        let kind: String
        switch mode {
        case .portrait: kind = phonePortrait ? "phonePortrait" : "portrait"
        case .widePortrait: kind = "widePortrait"
        case .landscape: kind = overlay ? "fullScreen" : "landscape"
        }
        return "\(kind)-\(Int(bounds.width.rounded()))x\(Int(bounds.height.rounded()))"
    }

    /// The whole area the layout covers.
    var bounds: CGRect { CGRect(origin: .zero, size: size) }

    /// This layout with the player's moved and resized controls, kept on screen.
    func applying(_ custom: CustomTouchLayout?) -> SkinLayout {
        guard let custom else { return self }
        var layout = self
        for control in controls {
            guard let frame = custom.frames[control.rawValue] else { continue }
            layout[control] = Self.clamp(frame, to: bounds)
        }
        layout.controlOpacity = custom.opacity
        return layout
    }

    /// Keeps a frame its size (no bigger than the area) and wholly inside the area.
    static func clamp(_ frame: CGRect, to area: CGRect) -> CGRect {
        guard !area.isEmpty else { return frame }
        var frame = frame
        frame.size.width = min(frame.width, area.width)
        frame.size.height = min(frame.height, area.height)
        frame.origin.x = min(max(frame.minX, area.minX), area.maxX - frame.width)
        frame.origin.y = min(max(frame.minY, area.minY), area.maxY - frame.height)
        return frame
    }
}

/// The player's arrangement of the controls for one console in one layout.
struct CustomTouchLayout: Codable, Equatable {
    /// Frames by control name; controls not listed stay where the default puts them.
    var frames: [String: CGRect] = [:]
    /// How solid the controls are drawn, 0.2–1.
    var opacity: Double = 1

    static let opacityRange = 0.2...1.0

    var isEmpty: Bool { frames.isEmpty && opacity == 1 }

    static func key(platform: GamePlatform, layoutID: String) -> String {
        "touchLayout.\(platform.rawValue).\(layoutID)"
    }

    static func load(platform: GamePlatform, layoutID: String, defaults: UserDefaults = .standard) -> CustomTouchLayout? {
        guard let data = defaults.data(forKey: key(platform: platform, layoutID: layoutID)) else { return nil }
        return try? JSONDecoder().decode(CustomTouchLayout.self, from: data)
    }

    func save(platform: GamePlatform, layoutID: String, defaults: UserDefaults = .standard) {
        let key = Self.key(platform: platform, layoutID: layoutID)
        if isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(self) {
            defaults.set(data, forKey: key)
        }
    }

    static func reset(platform: GamePlatform, layoutID: String, defaults: UserDefaults = .standard) {
        defaults.removeObject(forKey: key(platform: platform, layoutID: layoutID))
    }
}

/// Snapping while a control is dragged: its centre or edges line up with the
/// middle of the display, the game screen and the other controls, and with a
/// margin from the display's edges.
enum TouchSnap {
    static let distance: CGFloat = 8
    static let edgeMargin: CGFloat = 16

    /// A guide line the frame snapped to: x (vertical line) or y (horizontal line).
    enum Guide: Hashable {
        case vertical(CGFloat)
        case horizontal(CGFloat)
    }

    /// `frame` moved onto any guide within `distance`, and the guides it snapped to.
    static func snap(_ frame: CGRect, others: [CGRect], screen: CGRect, bounds: CGRect) -> (CGRect, [Guide]) {
        var xs: [CGFloat] = [bounds.midX], ys: [CGFloat] = [bounds.midY]
        if !screen.isEmpty { xs.append(screen.midX); ys.append(screen.midY) }
        for other in others where !other.isEmpty {
            xs.append(other.midX); ys.append(other.midY)
        }
        var frame = frame
        var guides: [Guide] = []

        // Centres first, then edge margins.
        if let x = nearest(frame.midX, in: xs) {
            frame.origin.x += x - frame.midX
            guides.append(.vertical(x))
        } else if abs(frame.minX - (bounds.minX + edgeMargin)) <= distance {
            frame.origin.x = bounds.minX + edgeMargin
            guides.append(.vertical(frame.minX))
        } else if abs(frame.maxX - (bounds.maxX - edgeMargin)) <= distance {
            frame.origin.x = bounds.maxX - edgeMargin - frame.width
            guides.append(.vertical(frame.maxX))
        }
        if let y = nearest(frame.midY, in: ys) {
            frame.origin.y += y - frame.midY
            guides.append(.horizontal(y))
        } else if abs(frame.minY - (bounds.minY + edgeMargin)) <= distance {
            frame.origin.y = bounds.minY + edgeMargin
            guides.append(.horizontal(frame.minY))
        } else if abs(frame.maxY - (bounds.maxY - edgeMargin)) <= distance {
            frame.origin.y = bounds.maxY - edgeMargin - frame.height
            guides.append(.horizontal(frame.maxY))
        }
        return (frame, guides)
    }

    private static func nearest(_ value: CGFloat, in candidates: [CGFloat]) -> CGFloat? {
        candidates.filter { abs($0 - value) <= distance }.min { abs($0 - value) < abs($1 - value) }
    }
}
