// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// On the foldable, a game follows how the phone is held, open or shut: upright when it is
/// held upright, sideways only when it is turned sideways. Folding or unfolding never turns
/// the game by itself; the skin is laid out afresh from the screen it lands on (its size and
/// safe area), so each fold, unfold and turn gets the right layout. Only the closed DS case
/// (`ClosedLidView`) is always sideways, and it turns its own drawing to the hinge side.
///
/// The cover screen's camera hole is at its outer edge, across from the hinge
/// (`ClosedLidLayout.hingeEdge` relies on this).
///
/// Opening the phone held upright: iOS can carry the cover screen's sideways orientation
/// onto the inside screen without the accelerometer noticing a turn, so the game stayed
/// sideways. On unfolding, if the phone itself is upright (or lying flat), the game is held
/// to upright until the phone is actually turned sideways.
@MainActor
enum FoldOrientation {
    enum Posture: Equatable { case closed, open, other }

    /// A game is on screen.
    static var gameShowing = false

    /// Which of the foldable's screens a screen of this size (either way up) is.
    static func posture(screen size: CGSize) -> Posture {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        guard long > 0, short / long > 0.6 else { return .other }
        if short >= 440 && short < 560 { return .closed }
        if short >= 600 && short < 700 { return .open }
        return .other
    }

    /// The orientations a game may take: whichever way the phone is held, on either screen.
    static func allowed(_ posture: Posture) -> UIInterfaceOrientationMask { .allButUpsideDown }

    /// Just unfolded with the phone upright: held upright until it's turned sideways.
    private(set) static var holdUpright = false
    private static var lastPosture: Posture = .other
    private static var observing = false

    /// What to allow on arriving at `posture` with the phone physically `device`: upright only
    /// when it was just opened and isn't being held sideways.
    static func holdsUpright(arriving posture: Posture, from previous: Posture, device: UIDeviceOrientation) -> Bool {
        posture == .open && previous == .closed && !device.isLandscape
    }

    /// For the app delegate: what this window may turn to now.
    static func supported(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let screen = window?.windowScene?.screen else { return .allButUpsideDown }
        return holdUpright ? .portrait : allowed(posture(screen: screen.bounds.size))
    }

    /// Called whenever the game's screen changes size (fold, unfold, turn).
    static func screenChanged(_ size: CGSize, scene: UIWindowScene?) {
        startObserving()
        let now = posture(screen: size)
        defer { lastPosture = now }
        guard now != lastPosture else { return }
        if holdsUpright(arriving: now, from: lastPosture, device: UIDevice.current.orientation) {
            holdUpright = true
        } else if holdUpright, now != .open {
            holdUpright = false
        }
        // Every fold or unfold: ask iOS again what's allowed, so nothing from the other screen lingers.
        update(scene)
    }

    /// The open screen can refuse to turn (it runs in a windowing mode that ignores orientation
    /// locks), leaving the game sideways although the phone is upright. Then the game turns its
    /// own picture and controls upright: the degrees to turn it by, 0 when iOS got it right.
    /// Only on the open foldable; never on other phones.
    static func counterTurn(posture: Posture, interface: UIInterfaceOrientation, device: UIDeviceOrientation,
                            holding: Bool) -> Double {
        guard posture == .open, interface.isLandscape else { return 0 }
        let upright = device == .portrait || (holding && !device.isLandscape && device != .portraitUpsideDown)
        guard upright else { return 0 }
        // Interface landscape right (home edge on the right): the phone was turned clockwise
        // back to upright, so the game turns counter-clockwise; and the other way about.
        return interface == .landscapeRight ? -90 : 90
    }

    static func counterTurn(scene: UIWindowScene?) -> Double {
        guard let scene else { return 0 }
        let geometry = scene.effectiveGeometry
        return counterTurn(posture: posture(screen: scene.coordinateSpace.bounds.size),
                           interface: geometry.interfaceOrientation,
                           device: UIDevice.current.orientation, holding: holdUpright)
    }

    /// A safe area seen from inside content turned by `degrees` (±90).
    static func turned(_ insets: UIEdgeInsets, by degrees: Double) -> UIEdgeInsets {
        if degrees < 0 { return UIEdgeInsets(top: insets.left, left: insets.bottom, bottom: insets.right, right: insets.top) }
        if degrees > 0 { return UIEdgeInsets(top: insets.right, left: insets.top, bottom: insets.left, right: insets.bottom) }
        return insets
    }

    private static func startObserving() {
        guard !observing else { return }
        observing = true
        UIDevice.current.beginGeneratingDeviceOrientationNotifications()
        NotificationCenter.default.addObserver(forName: UIDevice.orientationDidChangeNotification, object: nil, queue: .main) { _ in
            MainActor.assumeIsolated {
                // Turned sideways on purpose: let go.
                guard holdUpright, UIDevice.current.orientation.isLandscape else { return }
                holdUpright = false
                update(nil)
            }
        }
    }

    private static func update(_ scene: UIWindowScene?) {
        let scenes = scene.map { [$0] } ?? UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        for scene in scenes {
            for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
            // Holding upright asks for portrait; otherwise every way up is allowed again.
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: holdUpright ? .portrait : .allButUpsideDown)) { _ in }
        }
    }
}

/// Settings › About: tap the version seven times to show (or hide) a small panel over the
/// game with what the app sees of the screen. Shown only on screen; nothing is logged or sent.
enum FoldDiagnostics {
    static let key = "debug.foldOverlay"
    static var isOn: Bool { UserDefaults.standard.bool(forKey: key) }

    @MainActor static func text(size: CGSize, insets: UIEdgeInsets, scene: UIWindowScene?) -> String {
        func name(_ o: UIInterfaceOrientation) -> String {
            switch o {
            case .portrait: "portrait"
            case .portraitUpsideDown: "upside down"
            case .landscapeLeft: "landscape left"
            case .landscapeRight: "landscape right"
            default: "unknown"
            }
        }
        func name(_ o: UIDeviceOrientation) -> String {
            switch o {
            case .portrait: "portrait"
            case .portraitUpsideDown: "upside down"
            case .landscapeLeft: "landscape left"
            case .landscapeRight: "landscape right"
            case .faceUp: "face up"
            case .faceDown: "face down"
            default: "unknown"
            }
        }
        let posture = FoldOrientation.posture(screen: size)
        var lines = [
            "screen \(Int(size.width))×\(Int(size.height))  posture \(posture)",
            "interface \(scene.map { name($0.effectiveGeometry.interfaceOrientation) } ?? "?")  device \(name(UIDevice.current.orientation))",
            "insets t\(Int(insets.top)) l\(Int(insets.left)) b\(Int(insets.bottom)) r\(Int(insets.right))",
            "hold upright \(FoldOrientation.holdUpright)  turned \(Int(FoldOrientation.counterTurn(scene: scene)))°",
        ]
        if posture == .closed { lines.append("case hinge \(ClosedLidLayout.hingeEdge(size: size, insets: insets))") }
        return lines.joined(separator: "\n")
    }
}

extension View {
    /// A game screen.
    func followsFold() -> some View {
        modifier(FollowsFold())
    }
}

private struct FollowsFold: ViewModifier {
    func body(content: Content) -> some View {
        content
            .onAppear {
                FoldOrientation.gameShowing = true
                UIDevice.current.beginGeneratingDeviceOrientationNotifications()
            }
            .onDisappear { FoldOrientation.gameShowing = false }
    }
}
