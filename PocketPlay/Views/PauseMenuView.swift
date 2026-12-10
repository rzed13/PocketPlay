// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The pause menu: fades in over the frozen game with a blurred background,
/// a centred panel of tiles, and Home / Resume in the panel's bottom corners.
struct PauseMenuView: View {
    let title: String
    let accent: Color
    let landscape: Bool
    let session: EmulatorSession
    let canQuickLoad: Bool
    let onQuickSave: () -> Void
    let onQuickLoad: () -> Void
    let onScreenshot: () -> Void
    let onSaveStates: () -> Void
    /// Nil where the console has no cheats here (3DS).
    let onCheats: (() -> Void)?
    let recording: Bool
    let onRecord: (() -> Void)?
    let onEditLayout: () -> Void
    let onRestart: () -> Void
    let onHome: () -> Void
    let onResume: () -> Void
    /// Tilt or gyro games: makes the way the phone is held now count as level.
    let onSetLevel: (() -> Void)?
    /// DS games: offers the floating Blow button.
    let offersBlow: Bool

    @State private var speed: Int
    @State private var muted: Bool
    @State private var slow: Bool
    @AppStorage(HapticsSetting.key) private var haptics = true
    @AppStorage(RewindButton.shownKey) private var rewindButton = true
    @AppStorage(HardwareSettings.blowButtonKey) private var blowButton = false

    init(title: String, accent: Color, landscape: Bool, session: EmulatorSession, canQuickLoad: Bool,
         onQuickSave: @escaping () -> Void, onQuickLoad: @escaping () -> Void, onScreenshot: @escaping () -> Void,
         onSaveStates: @escaping () -> Void, onEditLayout: @escaping () -> Void, onRestart: @escaping () -> Void,
         onHome: @escaping () -> Void, onResume: @escaping () -> Void,
         onCheats: (() -> Void)? = nil, recording: Bool = false, onRecord: (() -> Void)? = nil,
         onSetLevel: (() -> Void)? = nil, offersBlow: Bool = false) {
        self.onSetLevel = onSetLevel
        self.offersBlow = offersBlow
        self.onCheats = onCheats
        self.recording = recording
        self.onRecord = onRecord
        self.title = title
        self.accent = accent
        self.landscape = landscape
        self.session = session
        self.canQuickLoad = canQuickLoad
        self.onQuickSave = onQuickSave
        self.onQuickLoad = onQuickLoad
        self.onScreenshot = onScreenshot
        self.onSaveStates = onSaveStates
        self.onEditLayout = onEditLayout
        self.onRestart = onRestart
        self.onHome = onHome
        self.onResume = onResume
        _speed = State(initialValue: session.speed)
        _muted = State(initialValue: session.audio.isMuted)
        _slow = State(initialValue: session.slowMotion)
    }

    var body: some View {
        ZStack {
            // Blurred, slightly darkened game behind; tapping it resumes.
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.black.opacity(0.28))
                .ignoresSafeArea()
                .onTapGesture(perform: onResume)
                .accessibilityLabel("Resume game")
                .accessibilityAddTraits(.isButton)

            panel
                .padding(20)
        }
        .environment(\.colorScheme, .dark)
    }

    private var columns: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    }

    private var panel: some View {
        VStack(spacing: 16) {
            Text(title)
                .font(.headline)
                .lineLimit(1)
                .foregroundStyle(.white)
                .accessibilityAddTraits(.isHeader)

            LazyVGrid(columns: columns, spacing: 12) {
                tile("Quick Save", symbol: "square.and.arrow.down", action: onQuickSave)
                    .accessibilityHint("Saves to the next free slot")
                tile("Quick Load", symbol: "square.and.arrow.up", action: onQuickLoad)
                    .disabled(!canQuickLoad)
                    .opacity(canQuickLoad ? 1 : 0.4)
                    .accessibilityHint("Loads your most recent quick save")
                tile("Save States", symbol: "square.stack.3d.up", action: onSaveStates)
                // Each press steps 2x → 4x → off; the menu stays open.
                // Off, it shows the speed the next press gives.
                tile("Fast Forward \(speed > 1 ? speed : 2)x", symbol: "forward.fill", isOn: speed > 1) {
                    speed = EmulatorSession.nextSpeed(after: speed)
                    session.speed = speed
                    if speed > 1 { slow = false; session.slowMotion = false }
                }
                .accessibilityValue(speed > 1 ? "\(speed) times speed" : "Off")
                tile("Slow Motion", symbol: "tortoise.fill", isOn: slow) {
                    slow.toggle()
                    session.slowMotion = slow
                    if slow { speed = 1 }
                }
                .accessibilityValue(slow ? "Half speed" : "Off")
                if session.rewind != nil {
                    tile(rewindButton ? "Rewind Button On" : "Rewind Button Off", symbol: "backward.fill", isOn: rewindButton) {
                        rewindButton.toggle()
                    }
                    .accessibilityHint("Shows the hold-to-rewind button over the game")
                }
                tile(muted ? "Sound Off" : "Sound On", symbol: muted ? "speaker.slash.fill" : "speaker.wave.2.fill",
                     isOn: !muted) {
                    muted.toggle()
                    session.audio.isMuted = muted
                }
                tile(haptics ? "Haptics On" : "Haptics Off", symbol: haptics ? "iphone.radiowaves.left.and.right" : "iphone.slash",
                     isOn: haptics) {
                    haptics.toggle()
                }
                tile("Screenshot", symbol: "camera.fill", action: onScreenshot)
                    .accessibilityHint("Saves the game screen to Photos and the Files app")
                if let onRecord {
                    tile(recording ? "Stop Recording" : "Record Clip", symbol: recording ? "stop.circle.fill" : "record.circle",
                         isOn: recording, action: onRecord)
                        .accessibilityHint("Records the game's picture and sound to Photos")
                }
                if let onCheats {
                    tile("Cheats", symbol: "wand.and.stars", action: onCheats)
                }
                if let onSetLevel {
                    tile("Set Level", symbol: "level.fill", action: onSetLevel)
                        .accessibilityHint("The way you hold the phone now counts as level for tilting")
                }
                if offersBlow {
                    tile(blowButton ? "Blow Button On" : "Blow Button Off", symbol: "wind", isOn: blowButton) {
                        blowButton.toggle()
                    }
                    .accessibilityHint("Shows a button to hold for blowing into the microphone")
                }
                tile("Edit Layout", symbol: "rectangle.and.hand.point.up.left", action: onEditLayout)
                    .accessibilityHint("Move and resize the on-screen controls")
                tile("Restart", symbol: "arrow.counterclockwise", action: onRestart)
            }

            HStack {
                Button(action: onHome) {
                    Label("Home", systemImage: "house.fill")
                        .font(.subheadline.weight(.semibold))
                        .padding(.horizontal, 16).padding(.vertical, 10)
                        .background(Color.white.opacity(0.12), in: Capsule())
                }
                .accessibilityHint("Saves your place and returns to the library")
                Spacer()
                // Picks a TV or speaker: a TV shows the game, the phone keeps the controls.
                AirPlayButton(activeTint: UIColor(accent))
                    .frame(width: 44, height: 44)
                    .background(Color.white.opacity(0.12), in: Circle())
                Spacer()
                Button(action: onResume) {
                    Label("Resume", systemImage: "play.fill")
                        .font(.headline)
                        .padding(.horizontal, 22).padding(.vertical, 12)
                        .background(accent, in: Capsule())
                }
            }
            .foregroundStyle(.white)
        }
        .padding(20)
        .frame(maxWidth: landscape ? 560 : 420)
        .background(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color(white: 0.12).opacity(0.82)))
        .overlay(RoundedRectangle(cornerRadius: 24, style: .continuous)
            .strokeBorder(Color.white.opacity(0.12)))
        .shadow(color: .black.opacity(0.4), radius: 24, y: 10)
    }

    private func tile(_ label: String, symbol: String, isOn: Bool? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 8) {
                Image(systemName: symbol)
                    .font(.title2)
                Text(label)
                    .font(.footnote.weight(.semibold))
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.8)
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity, minHeight: landscape ? 70 : 86)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(isOn == true ? accent : Color.white.opacity(0.10)))
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
        .accessibilityValue(isOn.map { $0 ? "On" : "Off" } ?? "")
    }
}
