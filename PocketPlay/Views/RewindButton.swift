// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Hold to rewind: a small button over the corner of the game screen, shown
/// when Rewind is on (Settings › Gameplay) and the pause menu's Rewind Button
/// is on. A controller's Rewind input does the same.
struct RewindButton: View {
    @ObservedObject var session: EmulatorSession
    @State private var held = false

    static let shownKey = "rewind.buttonShown"

    var body: some View {
        Image(systemName: "backward.fill")
            .font(.system(size: 15, weight: .bold))
            .foregroundStyle(.white)
            .frame(width: 40, height: 40)
            .background(Circle().fill(held ? Color.accentColor : Color.black.opacity(0.35)))
            .overlay(Circle().strokeBorder(Color.white.opacity(0.35)))
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { _ in
                    guard !held else { return }
                    held = true
                    session.input.setRewinding(true, source: .touch)
                }
                .onEnded { _ in
                    held = false
                    session.input.setRewinding(false, source: .touch)
                })
            .accessibilityLabel("Rewind")
            .accessibilityHint("Hold to go back in the game")
            .accessibilityAddTraits(.isButton)
    }
}

/// Shown over the game while it's rewinding.
struct RewindingBadge: View {
    @ObservedObject var session: EmulatorSession

    var body: some View {
        if session.isRewinding {
            Label("Rewinding", systemImage: "backward.fill")
                .font(.footnote.weight(.semibold))
                .padding(.horizontal, 12).padding(.vertical, 6)
                .background(.ultraThinMaterial, in: Capsule())
                .allowsHitTesting(false)
        }
    }
}
