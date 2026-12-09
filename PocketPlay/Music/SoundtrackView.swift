// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import UniformTypeIdentifiers

/// Library › ♫: soundtracks from Files › PocketPlay › Music.
struct SoundtrackListView: View {
    let documents: URL
    @ObservedObject private var player = SoundtrackPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var soundtracks: [Soundtrack] = []
    @State private var importing = false
    @State private var importMessage: String?
    @AppStorage(SoundtrackSettings.loopKey) private var loopTrack = false
    @AppStorage(SoundtrackSettings.lengthKey) private var defaultLength: Double = 150
    @AppStorage(SoundtrackSettings.fadeKey) private var fade: Double = 8

    private var folder: URL { SoundtrackCatalogue.folder(in: documents) }

    var body: some View {
        NavigationView {
            List {
                if soundtracks.isEmpty {
                    Section {
                        Text("No soundtracks yet. Tap + to add .gbs (Game Boy), .gsf/.minigsf (Game Boy Advance) "
                             + "or .spc (SNES) files, or put them in Files › PocketPlay › Music. Keep each game's "
                             + "tracks (and a GSF rip's .gsflib) together in one folder.")
                            .foregroundColor(.secondary)
                    }
                }
                ForEach(soundtracks) { soundtrack in
                    NavigationLink {
                        SoundtrackTracksView(soundtrack: soundtrack)
                    } label: {
                        VStack(alignment: .leading, spacing: 2) {
                            Text(soundtrack.title)
                            Text([soundtrack.console, soundtrack.artist, "\(soundtrack.tracks.count) tracks"]
                                .compactMap { $0 }.joined(separator: " · "))
                                .font(.footnote).foregroundColor(.secondary)
                        }
                    }
                    .accessibilityIdentifier("soundtrack.\(soundtrack.console).\(soundtrack.title)")
                }
            }
            .navigationTitle("Soundtracks")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Done") { dismiss() } }
                ToolbarItemGroup(placement: .primaryAction) {
                    Menu {
                        Toggle("Repeat Track", isOn: $loopTrack)
                        Picker("Track Length", selection: $defaultLength) {
                            Text("1:30").tag(90.0); Text("2:30").tag(150.0); Text("5:00").tag(300.0); Text("10:00").tag(600.0)
                        }
                        Picker("Fade Out", selection: $fade) {
                            Text("No Fade").tag(0.0); Text("5 Seconds").tag(5.0); Text("8 Seconds").tag(8.0); Text("15 Seconds").tag(15.0)
                        }
                    } label: { Image(systemName: "slider.horizontal.3") }
                        .accessibilityLabel("Playback Options")
                    Button { importing = true } label: { Image(systemName: "plus") }
                        .accessibilityLabel("Add Soundtracks")
                }
            }
            .safeAreaInset(edge: .bottom) { NowPlayingBar() }
            .fileImporter(isPresented: $importing, allowedContentTypes: [.data, .folder], allowsMultipleSelection: true) { result in
                if case .success(let urls) = result { importMessage = add(urls) }
                reload()
            }
            .alert(importMessage ?? "", isPresented: Binding(get: { importMessage != nil }, set: { if !$0 { importMessage = nil } })) {
                Button("OK", role: .cancel) {}
            }
            .onAppear(perform: reload)
        }
    }

    private func reload() { soundtracks = SoundtrackCatalogue.scan(folder) }

    /// Copies sound files (and folders of them) into the Music folder.
    private func add(_ urls: [URL]) -> String? {
        var skipped: [String] = []
        for url in urls {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
            let isFolder = (try? url.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory == true
            let ext = url.pathExtension.lowercased()
            guard isFolder || SoundtrackCatalogue.extensions.contains(ext) || ext == "gsflib" else {
                skipped.append(url.lastPathComponent)
                continue
            }
            let target = folder.appendingPathComponent(url.lastPathComponent)
            try? FileManager.default.removeItem(at: target)
            do { try FileManager.default.copyItem(at: url, to: target) } catch { skipped.append(url.lastPathComponent) }
        }
        return skipped.isEmpty ? nil : "Not added: " + skipped.joined(separator: ", ")
    }
}

struct SoundtrackTracksView: View {
    let soundtrack: Soundtrack
    @ObservedObject private var player = SoundtrackPlayer.shared

    var body: some View {
        List {
            ForEach(Array(soundtrack.tracks.enumerated()), id: \.element.id) { index, track in
                Button { player.play(soundtrack, track: index) } label: {
                    HStack {
                        Text("\(track.number)").monospacedDigit().foregroundColor(.secondary).frame(minWidth: 24, alignment: .trailing)
                        Text(track.title).foregroundColor(.primary)
                        Spacer()
                        if player.soundtrack?.id == soundtrack.id && player.trackIndex == index {
                            Image(systemName: player.isPlaying ? "speaker.wave.2.fill" : "speaker.fill")
                                .foregroundColor(.accentColor)
                        } else if let length = track.length {
                            Text(Self.time(length)).monospacedDigit().foregroundColor(.secondary)
                        }
                    }
                }
                .accessibilityIdentifier("track.\(track.title)")
            }
        }
        .navigationTitle(soundtrack.title)
        .safeAreaInset(edge: .bottom) { NowPlayingBar() }
    }

    static func time(_ seconds: Double) -> String {
        let s = Int(seconds.rounded())
        return String(format: "%d:%02d", s / 60, s % 60)
    }
}

/// The track playing, with play/pause and next.
struct NowPlayingBar: View {
    @ObservedObject private var player = SoundtrackPlayer.shared

    var body: some View {
        if let soundtrack = player.soundtrack, let track = player.track {
            HStack(spacing: 14) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(track.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                    Text(player.error ?? "\(soundtrack.title) · \(SoundtrackTracksView.time(player.elapsed))")
                        .font(.caption).foregroundColor(player.error == nil ? .secondary : .red).lineLimit(1)
                        .accessibilityIdentifier("nowplaying.detail")
                }
                Spacer()
                Button { player.togglePlay() } label: {
                    Image(systemName: player.isPlaying ? "pause.fill" : "play.fill").font(.title3)
                }
                .accessibilityLabel(player.isPlaying ? "Pause" : "Play")
                Button { player.next() } label: { Image(systemName: "forward.fill").font(.title3) }
                    .accessibilityLabel("Next Track")
                Button { player.stop() } label: { Image(systemName: "xmark").font(.body) }
                    .accessibilityLabel("Stop")
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(.regularMaterial)
        }
    }
}
