// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// The foldable's two screens, told apart by size. iOS turns the interface as the phone is
/// held (no orientation locks), and the closed DS case (`ClosedLidView`) turns only its own
/// drawing. One exception, `FoldMemory`: unfolding brings back the way up the open screen
/// had before the fold, as if the fold never happened.
@MainActor
enum FoldOrientation {
    enum Posture: Equatable { case closed, open, other }

    /// A game is on screen (What's New waits until it isn't).
    static var gameShowing = false

    /// Which of the foldable's screens a screen of this size (either way up) is.
    static func posture(screen size: CGSize) -> Posture {
        let short = min(size.width, size.height), long = max(size.width, size.height)
        guard long > 0, short / long > 0.6 else { return .other }
        if short >= 440 && short < 560 { return .closed }
        if short >= 600 && short < 700 { return .open }
        return .other
    }
}

/// Unfolding the foldable gives back the open screen's way up from before the fold.
///
/// Open and upright, folded top-down, the cover screen is read sideways; opened again while
/// still held that way, iOS carries the sideways reading onto the open screen. So: while
/// open, remember its interface orientation; on unfold, ask iOS for exactly that once, and
/// if iOS keeps another, the game turns its own picture and controls by the difference.
/// That lasts until a real turn: after the unfold has settled, a new interface orientation
/// or the phone turned to a different way up hands control back to iOS. Changes reported
/// during the unfold itself are ignored.
struct FoldMemory {
    /// How long after unfolding before turns count as the user's.
    static let settle: TimeInterval = 1.5

    private(set) var openOrientation: UIInterfaceOrientation?
    /// The way up being given back after an unfold, until a real turn.
    private(set) var restoring: UIInterfaceOrientation?
    private var lastPosture: FoldOrientation.Posture = .other
    private var unfoldedAt: TimeInterval = -.infinity
    private var lastInterface: UIInterfaceOrientation = .unknown

    /// A new screen size or interface orientation. Returns the orientation to request from
    /// iOS (once) when this is an unfold.
    mutating func observe(posture: FoldOrientation.Posture, interface: UIInterfaceOrientation,
                          at time: TimeInterval) -> UIInterfaceOrientation? {
        defer { lastPosture = posture; lastInterface = interface }
        var request: UIInterfaceOrientation?
        if posture == .open && lastPosture == .closed {
            // Unfolded: give back the way up from before the fold.
            if let before = openOrientation, before != .unknown {
                restoring = before
                unfoldedAt = time
                request = before
            }
        } else if posture == .open && lastPosture == .open {
            if restoring != nil, time - unfoldedAt >= Self.settle, interface != .unknown,
               lastInterface != .unknown, interface != lastInterface {
                // Settled: iOS turning the open screen now is a real turn.
                restoring = nil
            }
        } else if posture != .open && posture != .closed {
            restoring = nil
        }
        // Remember the open screen's way up (never during an unfold being given back).
        if posture == .open, restoring == nil, interface != .unknown { openOrientation = interface }
        if posture == .open, let restoring, interface == restoring, time - unfoldedAt >= Self.settle {
            // iOS has it right by itself: nothing left to give back.
            self.restoring = nil
        }
        if let restoring { openOrientation = restoring }
        return request
    }

    /// The phone was turned. Once the unfold has settled, a turn to another way up is the
    /// user's: hand control back to iOS.
    mutating func deviceTurned(to device: UIDeviceOrientation, at time: TimeInterval) {
        guard let restoring, time - unfoldedAt >= Self.settle else { return }
        let matching: UIInterfaceOrientation?
        switch device {
        case .portrait: matching = .portrait
        case .landscapeLeft: matching = .landscapeRight
        case .landscapeRight: matching = .landscapeLeft
        default: matching = nil
        }
        if let matching, matching != restoring { self.restoring = nil }
    }

    /// Degrees to turn the game (clockwise) while iOS shows `interface`: 0 unless giving back.
    func turn(for interface: UIInterfaceOrientation) -> Double {
        guard let restoring, interface != .unknown, interface != restoring else { return 0 }
        var d = Self.angle(restoring) - Self.angle(interface)
        while d > 180 { d -= 360 }
        while d <= -180 { d += 360 }
        return d
    }

    /// The interface's turn from the phone's own upright, clockwise.
    static func angle(_ o: UIInterfaceOrientation) -> Double {
        switch o {
        case .landscapeLeft: -90
        case .landscapeRight: 90
        case .portraitUpsideDown: 180
        default: 0
        }
    }

    /// A safe area seen from inside content turned by `degrees` (±90, 180).
    static func turned(_ i: UIEdgeInsets, by degrees: Double) -> UIEdgeInsets {
        switch degrees {
        case -90: UIEdgeInsets(top: i.left, left: i.bottom, bottom: i.right, right: i.top)
        case 90: UIEdgeInsets(top: i.right, left: i.top, bottom: i.left, right: i.bottom)
        case 180, -180: UIEdgeInsets(top: i.bottom, left: i.right, bottom: i.top, right: i.left)
        default: i
        }
    }
}

extension FoldOrientation {
    static var memory = FoldMemory()

    /// The current window scene's interface orientation and size changed (or may have).
    /// Returns the degrees to turn the game by.
    static func observe(scene: UIWindowScene?) -> Double {
        guard let scene else { return 0 }
        let interface = scene.effectiveGeometry.interfaceOrientation
        let now = ProcessInfo.processInfo.systemUptime
        if let request = memory.observe(posture: posture(screen: scene.coordinateSpace.bounds.size),
                                        interface: interface, at: now) {
            let mask: UIInterfaceOrientationMask
            switch request {
            case .landscapeLeft: mask = .landscapeLeft
            case .landscapeRight: mask = .landscapeRight
            case .portraitUpsideDown: mask = .portraitUpsideDown
            default: mask = .portrait
            }
            // Asked once; nothing is locked, so later turns still follow the phone.
            // iOS turns the screen a moment after the request, with its own rotation
            // animation; the game is already drawn the right way up, so that animation
            // would show it swinging away and back. Animations stay off until it lands.
            holdAnimations()
            scene.requestGeometryUpdate(.iOS(interfaceOrientations: mask)) { _ in
                DispatchQueue.main.async { releaseAnimations() }
            }
        } else if animationHold != nil, memory.turn(for: interface) == 0 {
            // The restored way up has landed: animations back on after this layout.
            DispatchQueue.main.async { releaseAnimations() }
        }
        return memory.turn(for: interface)
    }

    /// Longest the animations stay off if iOS never reports the turn.
    static let animationHoldLimit: TimeInterval = 1.0
    private(set) static var animationHold: DispatchWorkItem?

    static func holdAnimations(limit: TimeInterval = animationHoldLimit) {
        UIView.setAnimationsEnabled(false)
        animationHold?.cancel()
        let release = DispatchWorkItem { releaseAnimations() }
        animationHold = release
        DispatchQueue.main.asyncAfter(deadline: .now() + limit, execute: release)
    }

    static func releaseAnimations() {
        guard let hold = animationHold else { return }
        hold.cancel()
        animationHold = nil
        UIView.setAnimationsEnabled(true)
    }

    static func deviceTurned(scene: UIWindowScene?) -> Double {
        memory.deviceTurned(to: UIDevice.current.orientation, at: ProcessInfo.processInfo.systemUptime)
        return scene.map { memory.turn(for: $0.effectiveGeometry.interfaceOrientation) } ?? 0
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
        ]
        lines.append("open way up \(FoldOrientation.memory.openOrientation.map(name) ?? "?")  turned \(Int(scene.map { FoldOrientation.memory.turn(for: $0.effectiveGeometry.interfaceOrientation) } ?? 0))°")
        if posture == .closed { lines.append("case hinge \(ClosedLidLayout.hingeEdge(size: size, insets: insets))") }
        return lines.joined(separator: "\n")
    }
}

extension View {
    /// A game screen: marks a game as showing while it is on screen.
    func marksGameShowing() -> some View {
        onAppear { FoldOrientation.gameShowing = true }
            .onDisappear { FoldOrientation.gameShowing = false }
    }
}
