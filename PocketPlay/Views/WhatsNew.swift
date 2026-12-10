// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// What changed in each version, from ReleaseNotes.json (newest first). Shown once after
/// an update, and again from Settings › What's New.
struct ReleaseNotes: Decodable, Equatable {
    let version: String
    let notes: [String]

    init(version: String, notes: [String]) {
        self.version = version
        self.notes = notes
    }

    static let all: [ReleaseNotes] = {
        guard let url = Bundle.main.url(forResource: "ReleaseNotes", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [] }
        return (try? JSONDecoder().decode([ReleaseNotes].self, from: data)) ?? []
    }()

    static var currentVersion: String {
        Bundle.main.object(forInfoDictionaryKey: "CFBundleShortVersionString") as? String ?? "0"
    }

    /// Whether version `a` is older than `b` ("0.4.10" after "0.4.9").
    static func isOlder(_ a: String, than b: String) -> Bool {
        a.compare(b, options: .numeric) == .orderedAscending
    }

    /// The notes to show on opening `current` after last running `last`: every version after
    /// `last` up to `current`, newest first. Nothing on a fresh install (no `last`) or the same version.
    static func toShow(after last: String?, current: String, from all: [ReleaseNotes] = all) -> [ReleaseNotes] {
        guard let last, isOlder(last, than: current) else { return [] }
        return all.filter { isOlder(last, than: $0.version) && !isOlder(current, than: $0.version) }
            .sorted { isOlder($1.version, than: $0.version) }
    }
}

enum WhatsNewTracker {
    static let lastVersionKey = "whatsNew.lastVersion"

    /// Called on reaching the library: the notes to show now, recording this version as seen.
    static func pending(_ store: UserDefaults = .standard, current: String = ReleaseNotes.currentVersion,
                        installedBefore: Bool = installedBeforeThisLaunch) -> [ReleaseNotes] {
        let last = store.string(forKey: lastVersionKey)
        store.set(current, forKey: lastVersionKey)
        // Versions before 0.6.2 didn't note themselves: an older install shows this version's notes.
        if last == nil && installedBefore {
            return ReleaseNotes.all.filter { $0.version == current }
        }
        return ReleaseNotes.toShow(after: last, current: current)
    }

    /// Whether the library was made well before now (an update), not on this first launch.
    static var installedBeforeThisLaunch: Bool {
        let library = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("library.json")
        guard let made = (try? library.resourceValues(forKeys: [.creationDateKey]))?.creationDate else { return false }
        return made < Date().addingTimeInterval(-600)
    }
}

/// The list of changes, newest version first.
struct WhatsNewView: View {
    let releases: [ReleaseNotes]
    var showsContinue = false
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        List {
            ForEach(releases, id: \.version) { release in
                Section("Version \(release.version)") {
                    ForEach(release.notes, id: \.self) { note in
                        Label(note, systemImage: "sparkle").labelStyle(NoteLabelStyle())
                    }
                }
            }
        }
        .navigationTitle("What's New")
        .safeAreaInset(edge: .bottom) {
            if showsContinue {
                Button { dismiss() } label: {
                    Text("Continue").frame(maxWidth: .infinity)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .padding()
                .background(.bar)
            }
        }
    }
}

private struct NoteLabelStyle: LabelStyle {
    func makeBody(configuration: Configuration) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            configuration.icon.foregroundStyle(.tint).font(.footnote)
            configuration.title
        }
    }
}

extension View {
    /// The library: the user guide on first launch, else after an update what changed, once (never over a game).
    func whatsNewAfterUpdate() -> some View { modifier(WhatsNewAfterUpdate()) }
}

private struct WhatsNewAfterUpdate: ViewModifier {
    @State private var releases: [ReleaseNotes] = []
    /// The user guide, shown once in place of What's New (which stays in Settings).
    @State private var guide = false

    func body(content: Content) -> some View {
        content
            .task {
                guard !FoldOrientation.gameShowing, releases.isEmpty, !guide else { return }
                let pending = WhatsNewTracker.pending()
                if UserGuide.shouldShow() {
                    UserGuide.markShown()
                    guide = true
                } else {
                    releases = pending
                }
            }
            .sheet(isPresented: Binding(get: { (guide || !releases.isEmpty) && !FoldOrientation.gameShowing },
                                        set: { if !$0 { releases = []; guide = false } })) {
                NavigationStack {
                    if guide {
                        UserGuideView(standalone: true)
                    } else {
                        WhatsNewView(releases: releases, showsContinue: true)
                    }
                }
            }
    }
}
