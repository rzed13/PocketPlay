// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import AVKit
import SwiftUI
import UIKit

/// The game on a TV or external display (AirPlay or a cable).
///
/// When the system connects an external screen, PocketPlay takes it over
/// instead of mirroring the phone: the TV shows the game alone, full-size at
/// its own aspect ratio with the screen effects, and the phone keeps the
/// controls. Frames still come from the phone's emulator loop; each one is
/// drawn on whichever screen is showing the game. Disconnecting puts the game
/// back on the phone without pausing it.
@MainActor
final class TVOutput: ObservableObject {
    static let shared = TVOutput()

    /// True while an external display is connected.
    @Published private(set) var isConnected = false
    /// True while a game is open, so the TV shows it.
    @Published private(set) var isShowingGame = false

    private var window: UIWindow?
    private var screenView: ScreenUIView?
    private var idleView: UIView?
    /// The newest frame, kept for whichever screen takes over the game.
    private(set) var lastFrame: VideoFrame?
    private var platform = GamePlatform.gb

    /// True when frames should go to the TV instead of the phone.
    var isPlayingOnTV: Bool { isConnected && isShowingGame }

    private init() {}

    // MARK: The external screen

    func attach(_ scene: UIWindowScene) {
        let window = UIWindow(windowScene: scene)
        let controller = UIViewController()
        controller.view.backgroundColor = .black
        window.rootViewController = controller
        window.isHidden = false
        self.window = window

        let idle = Self.makeIdleView()
        idle.frame = controller.view.bounds
        idle.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        controller.view.addSubview(idle)
        idleView = idle

        isConnected = true
        if isShowingGame { showGameView() }
        NotificationCenter.default.post(name: .tvOutputChanged, object: nil)
    }

    func detach(_ scene: UIScene) {
        guard window?.windowScene === scene else { return }
        screenView?.removeFromSuperview()
        screenView = nil
        idleView = nil
        window?.isHidden = true
        window = nil
        isConnected = false
        NotificationCenter.default.post(name: .tvOutputChanged, object: nil)
    }

    // MARK: The game

    /// A game's screen appeared on the phone.
    func beginGame(platform: GamePlatform) {
        self.platform = platform
        screenView?.platform = platform
        guard !isShowingGame else { return }
        isShowingGame = true
        if isConnected { showGameView() }
        NotificationCenter.default.post(name: .tvOutputChanged, object: nil)
    }

    /// The game closed: the TV goes back to its idle screen.
    func endGame() {
        guard isShowingGame else { return }
        isShowingGame = false
        lastFrame = nil
        screenView?.removeFromSuperview()
        screenView = nil
        idleView?.isHidden = false
        NotificationCenter.default.post(name: .tvOutputChanged, object: nil)
    }

    /// Every frame passes through here; it's drawn on the TV while one is showing the game.
    /// Returns true when the TV drew it, so the phone doesn't have to.
    @discardableResult
    func show(_ frame: VideoFrame) -> Bool {
        lastFrame = frame
        guard isPlayingOnTV, let screenView else { return false }
        screenView.show(frame)
        return true
    }

    private func showGameView() {
        guard let root = window?.rootViewController?.view, screenView == nil else { return }
        let view = ScreenUIView()
        view.platform = platform
        view.frame = root.bounds
        view.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.accessibilityLabel = "Game screen on TV"
        root.addSubview(view)
        screenView = view
        idleView?.isHidden = true
        // A paused game shows its frozen frame straight away.
        if let lastFrame { view.show(lastFrame) }
    }

    /// The wordmark shown on the TV while no game is open.
    private static func makeIdleView() -> UIView {
        let view = UIView()
        view.backgroundColor = .black
        let label = UILabel()
        label.text = "PocketPlay"
        label.font = .systemFont(ofSize: 56, weight: .heavy)
        label.textColor = UIColor(white: 1, alpha: 0.85)
        label.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(label)
        NSLayoutConstraint.activate([
            label.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            label.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
        return view
    }
}

extension Notification.Name {
    /// Posted when a TV connects or disconnects, or a game starts or ends showing on it.
    static let tvOutputChanged = Notification.Name("PocketPlay.tvOutputChanged")
}

// MARK: - Scenes

/// Hands external-display scenes to `TVOutput`; the app's own window is left to SwiftUI.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, configurationForConnecting session: UISceneSession,
                     options: UIScene.ConnectionOptions) -> UISceneConfiguration {
        let configuration = UISceneConfiguration(name: nil, sessionRole: session.role)
        if session.role == .windowExternalDisplayNonInteractive {
            configuration.delegateClass = TVSceneDelegate.self
        }
        return configuration
    }

    /// On the foldable a game's way up follows the fold (see `FoldOrientation`).
    func application(_ application: UIApplication, supportedInterfaceOrientationsFor window: UIWindow?) -> UIInterfaceOrientationMask {
        MainActor.assumeIsolated { FoldOrientation.supported(for: window) }
    }
}

@MainActor
final class TVSceneDelegate: NSObject, UIWindowSceneDelegate {
    var window: UIWindow?

    func scene(_ scene: UIScene, willConnectTo session: UISceneSession, options: UIScene.ConnectionOptions) {
        guard let scene = scene as? UIWindowScene else { return }
        TVOutput.shared.attach(scene)
    }

    func sceneDidDisconnect(_ scene: UIScene) {
        TVOutput.shared.detach(scene)
    }
}

// MARK: - Phone side

/// Covers the phone's game screen while the game is on the TV.
struct PlayingOnTVView: View {
    var body: some View {
        ZStack {
            Color.black
            VStack(spacing: 10) {
                Image(systemName: "tv")
                    .font(.system(size: 34, weight: .semibold))
                Text("Playing on TV")
                    .font(.headline)
            }
            .foregroundStyle(.white.opacity(0.75))
        }
        .accessibilityElement(children: .combine)
    }
}

/// The system AirPlay button: picks the TV or speaker the game plays on.
struct AirPlayButton: UIViewRepresentable {
    var tint: UIColor = .white
    var activeTint: UIColor

    func makeUIView(context: Context) -> AVRoutePickerView {
        let picker = AVRoutePickerView()
        picker.prioritizesVideoDevices = true
        picker.backgroundColor = .clear
        picker.accessibilityLabel = "AirPlay"
        return picker
    }

    func updateUIView(_ picker: AVRoutePickerView, context: Context) {
        picker.tintColor = tint
        picker.activeTintColor = activeTint
    }
}
