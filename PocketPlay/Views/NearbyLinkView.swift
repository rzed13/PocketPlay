// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import SwiftUI

/// Link Cable… › With a Nearby Phone: finds the other phone, then plays this
/// phone's game linked to it.
struct NearbyLinkView: View {
    let game: Game
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @StateObject private var nearby: NearbyLink
    /// Once linked, this phone's game stays up, even after the other phone goes.
    @State private var linkedAs: (player: Int, other: String)?

    init(game: Game) {
        self.game = game
        _nearby = StateObject(wrappedValue: NearbyLink(game: game))
    }

    var body: some View {
        Group {
            if let linkedAs {
                NearbyPlayView(nearby: nearby, player: linkedAs.player, other: linkedAs.other)
            } else {
                lobby
            }
        }
        .onAppear { nearby.startLooking() }
        .onReceive(nearby.$phase) { phase in
            if case .linked(let player, let other) = phase, linkedAs == nil { linkedAs = (player, other) }
        }
    }

    private var lobby: some View {
        NavigationView {
            List {
                Section {
                    let mine = nearby.peers.filter { $0.family == nearby.familyKey && $0.version == NearbyLink.protocolVersion }
                    if mine.isEmpty {
                        HStack(spacing: 10) {
                            ProgressView()
                            Text("Looking for nearby phones…").foregroundColor(.secondary)
                        }
                    }
                    ForEach(mine) { peer in
                        Button { nearby.ask(peer) } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(peer.name).foregroundColor(.primary)
                                Text(peer.game).font(.footnote).foregroundColor(.secondary)
                            }
                        }
                        .accessibilityIdentifier("nearby.peer.\(peer.game)")
                    }
                } header: {
                    Text("Phones nearby")
                } footer: {
                    Text("On the other phone, open PocketPlay, touch and hold a "
                         + (nearby.family == .gba ? "Game Boy Advance" : "Game Boy or Game Boy Color")
                         + " game, and choose Link Cable… › With a Nearby Phone. Then tap it here. "
                         + "Each phone plays its own game and keeps its own save. No internet needed: "
                         + "the phones talk over Wi-Fi or Bluetooth.")
                }
                if case .asking(let name) = nearby.phase {
                    Section { Text("Asking \(name)…").foregroundColor(.secondary) }
                }
                if case .ended(let reason) = nearby.phase {
                    Section { Text(reason).foregroundColor(.secondary) }
                }
            }
            .navigationTitle("Link with a Nearby Phone")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Cancel") { nearby.leave(); dismiss() }
                }
            }
            .alert(askedTitle, isPresented: .constant(isAsked)) {
                Button("Link") { nearby.answer(true) }
                Button("Not Now", role: .cancel) { nearby.answer(false) }
            } message: {
                Text("You play \(game.title); they play \(askedGame).")
            }
        }
    }

    private var isAsked: Bool {
        if case .asked = nearby.phase { return true }
        return false
    }

    private var askedTitle: String {
        if case .asked(let name, _) = nearby.phase { return "Link with \(name)?" }
        return ""
    }

    private var askedGame: String {
        if case .asked(_, let other) = nearby.phase { return other }
        return ""
    }
}

/// This phone's game, linked to the other phone's.
struct NearbyPlayView: View {
    @ObservedObject var nearby: NearbyLink
    let player: Int
    let other: String
    @EnvironmentObject private var library: GameLibrary
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var controllers = GameControllerInput(input: InputState())
    @State private var linked: NearbyGame?
    @State private var error: String?
    @State private var showingMenu = false

    var body: some View {
        GeometryReader { safe in
          GeometryReader { geo in
            let insets = safe.safeAreaInsets
            let platform = nearby.game.platform
            let layout = SkinLayout(size: geo.size,
                                    insets: UIEdgeInsets(top: insets.top, left: insets.leading,
                                                         bottom: insets.bottom, right: insets.trailing),
                                    platform: platform)
            ZStack(alignment: .topLeading) {
                Color.black
                if let linked {
                    ScreenView(session: linked.session, platform: platform, usesTV: false)
                        .frame(width: layout.screen.width, height: layout.screen.height)
                        .offset(x: layout.screen.minX, y: layout.screen.minY)
                        .allowsHitTesting(false)
                    ControllerSkin(layout: layout, style: SkinStyle(platform: platform), input: linked.session.input,
                                   onHome: quit) {
                        showingMenu = true
                    }
                    if !layout.home.isEmpty {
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
                    NearbyStatus(game: linked, player: player, other: other)
                        .offset(x: layout.screen.minX + 6, y: layout.screen.minY + 6)
                } else if let error {
                    VStack(spacing: 16) {
                        Text(error).multilineTextAlignment(.center).foregroundColor(.white)
                        Button("Close") { quit() }.buttonStyle(.borderedProminent)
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
            Button("Unplug and Go Home", role: .destructive) { quit() }
            Button("Keep Playing", role: .cancel) {}
        }
        .onAppear(perform: start)
        .onChange(of: scenePhase) { (phase: ScenePhase) in
            guard let linked else { return }
            if phase == .active {
                if !linked.session.audio.isEngineRunning { linked.session.audio.start() }
                linked.setPaused(false)
            } else {
                // The other phone waits meanwhile.
                linked.setPaused(true)
                linked.session.perform { _ = emu_flush_save($0) }
            }
        }
    }

    private func start() {
        guard linked == nil else { return }
        EmulatorSession.closeAll()
        let files: (rom: URL, save: URL) = (try? library.launchFiles(for: nearby.game))
            ?? (library.romURL(for: nearby.game), library.saveURL(for: nearby.game))
        do {
            let linked = try NearbyGame(nearby: nearby, player: player, rom: files.rom, save: files.save)
            controllers.retarget(to: linked.session.input)
            controllers.onMenuPressed = { showingMenu = true }
            self.linked = linked
            linked.start()
            library.markPlayed(nearby.game)
        } catch {
            self.error = "The game couldn't be started: \(error.localizedDescription)"
            nearby.leave()
        }
    }

    /// Home: unplugs, writes the save and goes back to the library.
    private func quit() {
        linked?.close()
        linked = nil
        nearby.leave()
        dismiss()
    }
}

private struct NearbyStatus: View {
    @ObservedObject var game: NearbyGame
    let player: Int
    let other: String

    var body: some View {
        let text = game.alone ? "\(other) left: playing alone"
            : game.waiting ? "Waiting for \(other)…"
            : "Player \(player + 1) · linked with \(other)"
        Text(text)
            .font(.caption.weight(.semibold))
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(.black.opacity(0.55), in: Capsule())
            .foregroundColor(.white)
            .allowsHitTesting(false)
            .accessibilityIdentifier("nearby.status")
    }
}
