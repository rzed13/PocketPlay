// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// A short guide to the app: shown once on first launch, and again from Settings › User Guide.
enum UserGuide {
    static let shownKey = "userGuideShown"

    struct Page: Identifiable, Equatable {
        let title: String
        let symbol: String
        let points: [String]
        var id: String { title }
    }

    static let n3dsNote = "3DS games must be unencrypted copies. Some may run below full speed, depending on the game and your phone."

    static let pages: [Page] = [
        Page(title: "Welcome to PocketPlay", symbol: "gamecontroller.fill", points: [
            "Play your own Game Boy, Game Boy Color, Game Boy Advance, SNES, DS and 3DS games.",
            "This guide takes a minute. You can open it again any time from Settings › User Guide.",
        ]),
        Page(title: "Adding Games", symbol: "plus.circle.fill", points: [
            "Tap + in the library to pick games from Files.",
            "Or copy them into Files › On My iPhone › PocketPlay › ROMs, or use Open In or Share from another app.",
            ".zip and .7z files are opened for you.",
            "Patches (.ips, .ups, .bps): touch and hold a game › Game Settings › Add Patch….",
        ]),
        Page(title: "Your Files", symbol: "folder.fill", points: [
            "PocketPlay's folder in Files has ROMs (your games), Saves (in-game saves) and States (save states).",
            "Deleting a file in Files doesn't delete anything in PocketPlay. To delete a save, touch and hold the game › Delete Save….",
        ]),
        Page(title: "Save Sync", symbol: "arrow.triangle.2.circlepath.icloud.fill", points: [
            "Settings › Save Sync keeps saves and states in step across your devices with iCloud or Google Drive.",
            "It syncs the games that are on this device. To get your games on another device, use Save Sync › ROMs › Download All.",
        ]),
        Page(title: "Playing", symbol: "play.circle.fill", points: [
            "Menu pauses the game: save states, rewind, fast forward, cheats, screenshots and more.",
            "Home saves your place and goes back to the library.",
            "Edit Layout in the menu moves and resizes the on-screen buttons.",
            "Game controllers and keyboards work too: set their buttons in Settings › Controllers.",
        ]),
        Page(title: "Link Cable", symbol: "cable.connector", points: [
            "Trade and battle in GBA, Game Boy and Game Boy Color games: touch and hold a game › Link Cable….",
            "Pick player 2's game to play both on this phone, or With a Nearby Phone to link with a friend's phone running PocketPlay.",
        ]),
        Page(title: "Phone as Hardware", symbol: "iphone.radiowaves.left.and.right", points: [
            "Tilt games: tilt and turn your phone. Pause menu › Set Level makes the way you're holding it count as level.",
            "Rumble games buzz your phone, or your controller.",
            "DS games that listen can hear your phone's microphone: turn it on in Settings › Hardware. Or use the Blow Button from the pause menu.",
            "In Low Power Mode, Battery Saver keeps 3DS games lighter and fast forward at 2x.",
        ]),
        Page(title: "3DS Games", symbol: "square.stack.fill", points: [
            n3dsNote,
            "Settings › Display › 3DS › Resolution trades sharpness for speed.",
        ]),
    ]

    /// Whether to show the guide on reaching the library: once, ever.
    static func shouldShow(_ defaults: UserDefaults = .standard) -> Bool {
        !defaults.bool(forKey: shownKey)
    }

    static func markShown(_ defaults: UserDefaults = .standard) {
        defaults.set(true, forKey: shownKey)
    }
}

/// The guide's pages, swiped through or stepped with Next.
struct UserGuideView: View {
    /// Shown by itself on first launch, with a Done button; otherwise pushed from Settings.
    var standalone = false
    @Environment(\.dismiss) private var dismiss
    @State private var page = 0

    var body: some View {
        VStack(spacing: 0) {
            TabView(selection: $page) {
                ForEach(Array(UserGuide.pages.enumerated()), id: \.offset) { index, item in
                    GuidePage(page: item).tag(index)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .always))
            .indexViewStyle(.page(backgroundDisplayMode: .always))

            Button {
                if page < UserGuide.pages.count - 1 {
                    withAnimation { page += 1 }
                } else {
                    dismiss()
                }
            } label: {
                Text(page < UserGuide.pages.count - 1 ? "Next" : (standalone ? "Start Playing" : "Done"))
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(.borderedProminent)
            .controlSize(.large)
            .padding()
            .accessibilityIdentifier("guide.next")
        }
        .navigationTitle("User Guide")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if standalone {
                ToolbarItem(placement: .cancellationAction) {
                    Button("Skip") { dismiss() }.accessibilityIdentifier("guide.skip")
                }
            }
        }
    }
}

private struct GuidePage: View {
    let page: UserGuide.Page

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Image(systemName: page.symbol)
                    .font(.system(size: 44))
                    .foregroundStyle(.tint)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 24)
                Text(page.title)
                    .font(.title2.bold())
                    .frame(maxWidth: .infinity)
                    .multilineTextAlignment(.center)
                    .accessibilityAddTraits(.isHeader)
                ForEach(page.points, id: \.self) { point in
                    Label(point, systemImage: "circle.fill")
                        .labelStyle(GuidePointStyle())
                }
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 48)
            .frame(maxWidth: 560)
            .frame(maxWidth: .infinity)
        }
    }
}

private struct GuidePointStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.font(.system(size: 6)).foregroundStyle(.tint)
            configuration.title
        }
    }
}
