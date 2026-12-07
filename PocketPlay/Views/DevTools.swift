// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

// TEMPORARY testing tools. Compiled only when SHOW_DEV_TOOLS is set (project.yml).
// To remove: delete this file, the two `#if SHOW_DEV_TOOLS` blocks in
// SettingsView.swift and SkinColors.swift, and the flag in project.yml.

#if SHOW_DEV_TOOLS
import SwiftUI

enum DevSettings {
    static let showAllPreviewsKey = "devShowAllPreviews"
}

/// Settings › Developer.
struct DeveloperSection: View {
    @AppStorage(DevSettings.showAllPreviewsKey) private var showAllPreviews = false

    var body: some View {
        Section {
            Toggle("Show All Device Previews", isOn: $showAllPreviews)
        } header: {
            Text("Developer")
        } footer: {
            Text("Testing only. Shows every phone shape in Skins, not just this one's.")
        }
    }
}

/// Every layout the skins have to work on, for checking them from one phone.
struct AllDevicePreviews: View {
    let platform: GamePlatform
    let color: SkinColor

    private struct Entry: Identifiable {
        let label: String
        let shape: PreviewShape
        var id: String { label }
        var landscape: Bool { shape.size.width > shape.size.height }
    }

    private static func phone(_ name: String, short: CGFloat, long: CGFloat, island: Bool, radius: CGFloat) -> [Entry] {
        let top: CGFloat = island ? (short >= 430 ? 62 : 59) : 20
        return [
            Entry(label: "\(name) · Portrait",
                  shape: PreviewShape(size: CGSize(width: short, height: long),
                                      insets: UIEdgeInsets(top: top, left: 0, bottom: island ? 34 : 0, right: 0),
                                      cornerRadius: radius)),
            Entry(label: "\(name) · Landscape",
                  shape: PreviewShape(size: CGSize(width: long, height: short),
                                      insets: island ? UIEdgeInsets(top: 0, left: top, bottom: 21, right: top) : .zero,
                                      cornerRadius: radius)),
        ]
    }

    private static let entries: [Entry] =
        [Entry(label: "Foldable · Closed", shape: .foldableClosed),
         Entry(label: "Foldable · Closed Landscape", shape: .foldableClosedLandscape),
         Entry(label: "Foldable · Open", shape: .foldableOpen),
         Entry(label: "Foldable · Open Landscape", shape: .foldableOpenLandscape)]
        + phone("Home Button 375×667", short: 375, long: 667, island: false, radius: 0)
        + phone("Standard 393×852", short: 393, long: 852, island: true, radius: 55)
        + phone("Large 440×956", short: 440, long: 956, island: true, radius: 62)

    var body: some View {
        VStack(spacing: 16) {
            ForEach(Self.entries) { entry in
                VStack(spacing: 4) {
                    // The largest size that fits the width there is.
                    ViewThatFits(in: .horizontal) {
                        ForEach([1.0, 0.8, 0.6, 0.45], id: \.self) { scale in
                            SkinPreview(platform: platform, color: color, shape: entry.shape,
                                        height: (entry.landscape ? 150 : 260) * scale)
                        }
                    }
                    Text(entry.label).font(.caption).foregroundStyle(.secondary)
                    Text("\(Int(entry.shape.size.width))×\(Int(entry.shape.size.height)) · insets \(describe(entry.shape.insets))")
                        .font(.caption2).foregroundStyle(.tertiary)
                }
                .frame(maxWidth: .infinity)
            }
        }
    }

    private func describe(_ i: UIEdgeInsets) -> String {
        "T\(Int(i.top)) L\(Int(i.left)) B\(Int(i.bottom)) R\(Int(i.right))"
    }
}
#endif
