// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Library › (touch and hold a GBA, Game Boy or Game Boy Color game) › Link Cable…: choose player 2's game.
struct LinkCablePicker: View {
    let first: Game
    let games: [Game]
    let onLink: (Game) -> Void
    /// With a Nearby Phone: the other player is on another phone.
    var onNearby: (() -> Void)?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationView {
            List {
                if let onNearby {
                    Section {
                        Button(action: onNearby) {
                            Label("With a Nearby Phone", systemImage: "antenna.radiowaves.left.and.right")
                        }
                        .accessibilityIdentifier("link.nearby")
                    } footer: {
                        Text("Link with a friend's phone, or your other one. Each plays its own game and keeps its own save.")
                    }
                }
                Section {
                    ForEach(games) { game in
                        Button { onLink(game) } label: {
                            HStack {
                                Text(game.title).foregroundColor(.primary)
                                Spacer()
                                if game.id == first.id {
                                    Text("Second save").font(.footnote).foregroundColor(.secondary)
                                }
                            }
                        }
                        .accessibilityIdentifier("link.partner.\(game.title)")
                    }
                } header: {
                    Text("On this phone, player 2 plays")
                } footer: {
                    Text("Both games run on this device, joined by a link cable, for trading and battles. "
                         + "Tap the small screen to switch players. If both play \(first.title), "
                         + "player 2 gets a save of its own, in Files › PocketPlay › Link Cable.")
                }
            }
            .navigationTitle("Link Cable")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
            }
        }
    }
}

/// The two games' pair: player 1 and player 2, for `fullScreenCover(item:)`.
struct LinkPair: Identifiable {
    let first: Game
    let second: Game
    var id: String { first.id.uuidString + second.id.uuidString }
}

/// Two games joined by a link cable. The game being played fills the
/// screen with its controls; the other shows small in the corner. Tap it to
/// switch: the touch controls, a game controller and the sound follow.
struct LinkPlayView: View {
    let pair: LinkPair
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controllers = GameControllerInput(input: InputState())
    @State private var cable: LinkCable?
    @State private var active = 0
    @State private var error: String?
    @State private var showingMenu = false

    var body: some View {
        GeometryReader { safe in
          GeometryReader { geo in
            let insets = safe.safeAreaInsets
            let platforms = [pair.first.platform, pair.second.platform]
            let layout = SkinLayout(size: geo.size,
                                    insets: UIEdgeInsets(top: insets.top, left: insets.leading,
                                                         bottom: insets.bottom, right: insets.trailing),
                                    platform: platforms[active])
            ZStack(alignment: .topLeading) {
                Color.black
                if let cable {
                    let main = cable.players[active], other = cable.players[1 - active]
                    ScreenView(session: main, platform: platforms[active], usesTV: false)
                        .id("main\(active)")
                        .frame(width: layout.screen.width, height: layout.screen.height)
                        .offset(x: layout.screen.minX, y: layout.screen.minY)
                        .allowsHitTesting(false)
                    ControllerSkin(layout: layout, style: SkinStyle(platform: platforms[active]), input: main.input, onHome: quit) {
                        showingMenu = true
                    }
                    if !layout.home.isEmpty {
                        // The skin draws Home itself; this names it for VoiceOver and the walk-throughs.
                        Color.clear
                            .frame(width: layout.home.width, height: layout.home.height)
                            .offset(x: layout.home.minX, y: layout.home.minY)
                            .allowsHitTesting(false)
                            .accessibilityElement()
                            .accessibilityLabel("Home")
                            .accessibilityAddTraits(.isButton)
                            .accessibilityIdentifier("link.home")
                            .accessibilityAction { quit() }
                    }
                    let otherAspect: CGFloat = platforms[1 - active] == .gba ? 2.0 / 3 : 0.9
                    let small = CGSize(width: layout.screen.width * 0.34, height: layout.screen.width * 0.34 * otherAspect)
                    Button { switchPlayers() } label: {
                        ScreenView(session: other, platform: platforms[1 - active], usesTV: false)
                            .id("small\(active)")
                            .frame(width: small.width, height: small.height)
                            .allowsHitTesting(false)
                            .overlay(alignment: .bottomLeading) {
                                Text("P\(2 - active)")
                                    .font(.caption2.weight(.bold))
                                    .padding(.horizontal, 5).padding(.vertical, 2)
                                    .background(.black.opacity(0.6), in: Capsule())
                                    .foregroundColor(.white)
                                    .padding(4)
                            }
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(.white.opacity(0.8), lineWidth: 1.5))
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("Switch to player \(2 - active)")
                    .accessibilityIdentifier("link.switch")
                    .offset(x: layout.screen.maxX - small.width - 6, y: layout.screen.minY + 6)
                    Text("Player \(active + 1)")
                        .font(.caption.weight(.semibold))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(.black.opacity(0.55), in: Capsule())
                        .foregroundColor(.white)
                        .offset(x: layout.screen.minX + 6, y: layout.screen.minY + 6)
                        .allowsHitTesting(false)
                        .accessibilityIdentifier("link.player")
                } else if let error {
                    VStack(spacing: 16) {
                        Text(error).multilineTextAlignment(.center).foregroundColor(.white)
                        Button("Close") { dismiss() }.buttonStyle(.borderedProminent)
                    }
                    .padding(32)
                    .frame(width: geo.size.width, height: geo.size.height)
                }
            }
          }
          .ignoresSafeArea()
        }
        .statusBarHidden()
        .confirmationDialog("Link Cable", isPresented: $showingMenu, titleVisibility: .visible) {
            Button("Switch to Player \(2 - active)") { switchPlayers() }
            Button("Unplug and Go Home", role: .destructive) { quit() }
            Button("Keep Playing", role: .cancel) {}
        }
        .onAppear(perform: start)
        .onChange(of: scenePhase) { phase in
            guard let cable else { return }
            if phase == .active {
                cable.players.forEach { if !$0.audio.isEngineRunning { $0.audio.start() } }
                cable.setPaused(false)
            } else {
                cable.setPaused(true)
                cable.flushSaves()
            }
        }
    }

    private func start() {
        guard cable == nil else { return }
        EmulatorSession.closeAll()
        let files = LinkCable.files(for: (pair.first, pair.second), in: library)
        do {
            let cable = try LinkCable(first: (pair.first, files[0].rom, files[0].save),
                                      second: (pair.second, files[1].rom, files[1].save))
            controllers.retarget(to: cable.players[0].input)
            controllers.onMenuPressed = { showingMenu = true }
            self.cable = cable
            cable.start()
            library.markPlayed(pair.first)
        } catch {
            self.error = "The games couldn't be linked: \(error.localizedDescription)"
        }
    }

    private func switchPlayers() {
        guard let cable else { return }
        cable.players[active].input.clear()
        active = 1 - active
        cable.active = active
        controllers.retarget(to: cable.players[active].input)
    }

    /// Home: unplugs the cable and closes both games, writing their saves. No
    /// resume point is kept: a game stopped mid-link would wake up alone, still
    /// waiting for the other one.
    private func quit() {
        guard let cable else { return dismiss() }
        cable.close()
        self.cable = nil
        dismiss()
    }
}
