// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Hardware: tilt, rumble, the DS microphone and Battery Saver.
struct HardwareSettingsView: View {
    @AppStorage(HardwareSettings.motionKey) private var motion = true
    @AppStorage(HardwareSettings.rumbleKey) private var rumble = true
    @AppStorage(HardwareSettings.dsMicKey) private var microphone = false
    @AppStorage(HardwareSettings.batterySaverKey) private var batterySaver = true
    @ObservedObject private var battery = BatterySaverMonitor.shared
    @State private var micBlocked = false

    var body: some View {
        Form {
            Section {
                Toggle("Use Phone Motion", isOn: $motion)
            } footer: {
                Text("Games made for tilt or turning cartridges read how you tilt and turn your phone. Pause menu › Set Level makes the way you're holding it count as level.")
            }
            Section {
                Toggle("Rumble", isOn: $rumble)
            } footer: {
                Text("Games made for rumble cartridges, and DS games that use the Rumble Pak, buzz your phone, or your controller if it can. This is separate from Haptic Feedback, the tap you feel on the on-screen buttons.")
            }
            Section {
                Toggle("Use Microphone for DS", isOn: Binding(get: { microphone }, set: setMicrophone))
            } footer: {
                Text("DS games that ask you to speak or blow hear your phone's microphone, only while a DS game is playing. Without it, turn on the pause menu's Blow Button and hold it to blow.")
            }
            Section {
                Toggle("Battery Saver in Low Power Mode", isOn: $batterySaver)
            } footer: {
                Text(battery.isActive
                     ? "On now: Low Power Mode is on, so 3DS games open at their own resolution and fast forward goes up to 2x."
                     : "While Low Power Mode is on, 3DS games open at their own resolution and fast forward goes up to 2x.")
            }
        }
        .navigationTitle("Hardware")
        .alert("Microphone Is Off for PocketPlay", isPresented: $micBlocked) {
            Button("Open Settings") {
                if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
            }
            Button("Not Now", role: .cancel) {}
        } message: {
            Text("To use it for DS games, turn on Microphone for PocketPlay in the Settings app.")
        }
        .onChange(of: motion) { _ in RunningHardware.settingsChanged() }
        .onChange(of: microphone) { _ in RunningHardware.settingsChanged() }
        .onAppear { battery.refresh() }
    }

    private func setMicrophone(_ on: Bool) {
        guard on else { microphone = false; return }
        MicSetup.enable(using: SystemMicPermission()) { step in
            microphone = step == .on
            micBlocked = step == .blocked
        }
    }
}

/// The hardware of the game left running in the background, if any, told about settings changes.
enum RunningHardware {
    static weak var current: GameHardware?
    static func settingsChanged() { current?.settingsChanged() }
}

/// Hold to blow into the DS microphone: noise in place of real sound.
struct BlowButton: View {
    let hardware: GameHardware
    @State private var held = false

    var body: some View {
        Image(systemName: "wind")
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
                    hardware.setBlowing(true)
                }
                .onEnded { _ in
                    held = false
                    hardware.setBlowing(false)
                })
            .accessibilityLabel("Blow")
            .accessibilityHint("Hold to blow into the microphone")
            .accessibilityAddTraits(.isButton)
    }
}
