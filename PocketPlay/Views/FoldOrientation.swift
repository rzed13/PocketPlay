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
/// The cover screen is upright with its camera hole in the top-right corner and the hinge
/// down its right-hand edge (`ClosedLidLayout.hingeEdge` relies on this).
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

    /// For the app delegate: what this window may turn to now.
    static func supported(for window: UIWindow?) -> UIInterfaceOrientationMask {
        guard let screen = window?.windowScene?.screen else { return .allButUpsideDown }
        return allowed(posture(screen: screen.bounds.size))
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
            .onAppear { FoldOrientation.gameShowing = true }
            .onDisappear { FoldOrientation.gameShowing = false }
    }
}
