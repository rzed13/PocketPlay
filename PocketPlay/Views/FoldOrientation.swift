// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// On the foldable, a game's orientation follows the fold rather than what iOS guesses
/// while the game moves between the two screens (it can come up upside down on the
/// cover screen, and stay sideways after opening). Folded shut, the cover screen is always
/// sideways with the phone's hinge along its top, like a closed handheld; opened, the game
/// starts upright, as the inside screen is held then, and turns freely after that.
///
/// The cover screen is upright with its camera hole in the top-right corner; the hinge
/// runs down its right-hand edge, so sideways with the hinge on top is landscape-right,
/// the camera then in the top-left corner.
@MainActor
enum FoldOrientation {
    enum Posture: Equatable { case closed, open, other }

    /// A game is on screen: only then does the fold decide the orientation.
    static var gameShowing = false {
        didSet {
            guard gameShowing != oldValue else { return }
            lastPosture = nil
            refresh()
        }
    }

    /// Which of the foldable's screens a screen of this size (either way up) is.
    static func posture(screen size: CGSize) -> Posture {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        guard long > 0, short / long > 0.6 else { return .other }
        if short >= 440 && short < 560 { return .closed }
        if short >= 600 && short < 700 { return .open }
        return .other
    }

    /// The orientations a game may take on this screen: only hinge-on-top when shut.
    static func allowed(_ posture: Posture) -> UIInterfaceOrientationMask {
        posture == .closed ? .landscapeRight : .allButUpsideDown
    }

    /// The orientation a game is turned to on arriving on this screen.
    static func arriving(_ posture: Posture) -> UIInterfaceOrientationMask? {
        switch posture {
        case .closed: return .landscapeRight
        case .open: return .portrait
        case .other: return nil
        }
    }

    /// For the app delegate: what this window may turn to now.
    static func supported(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard gameShowing, let screen = window?.windowScene?.screen else { return .allButUpsideDown }
        return allowed(posture(screen: screen.bounds.size))
    }

    private static var lastPosture: Posture?

    /// Call when the game's window may have moved between screens (its size changed):
    /// on arriving on the other screen, turns the game to that screen's way up.
    static func refresh() {
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let scene = scenes.first(where: { $0.activationState == .foregroundActive }) ?? scenes.first else { return }
        let posture = posture(screen: scene.screen.bounds.size)
        let moved = lastPosture != nil && posture != lastPosture
        lastPosture = posture
        for window in scene.windows { window.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations() }
        guard gameShowing, moved, let target = arriving(posture) else { return }
        UIView.performWithoutAnimation {
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: target)) { _ in }
        }
    }
}

extension View {
    /// A game screen: its orientation follows the foldable's fold.
    func followsFold() -> some View {
        modifier(FollowsFold())
    }
}

private struct FollowsFold: ViewModifier {
    func body(content: Content) -> some View {
        content
            .background(GeometryReader { geo in
                Color.clear.onChange(of: geo.size) { _ in FoldOrientation.refresh() }
            })
            .onAppear { FoldOrientation.gameShowing = true }
            .onDisappear { FoldOrientation.gameShowing = false }
    }
}
