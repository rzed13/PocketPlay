// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Display › Screen: the picture's size and place, and integer scaling.
struct ScreenFitSettingsSection: View {
    @AppStorage(ScreenFit.sizeKey) private var size = 1.0
    @AppStorage(ScreenFit.positionKey) private var position = ScreenPosition.center.rawValue
    @AppStorage(ScreenFit.integerKey) private var integer = false

    var body: some View {
        Section {
            VStack(alignment: .leading) {
                HStack {
                    Text("Screen Size")
                    Spacer()
                    Text("\(Int((size * 100).rounded()))%").foregroundStyle(.secondary).monospacedDigit()
                }
                Slider(value: $size, in: ScreenFit.sizes, step: 0.05)
                    .accessibilityLabel("Screen Size")
                    .accessibilityValue("\(Int((size * 100).rounded())) percent")
            }
            Picker("Screen Position", selection: $position) {
                ForEach(ScreenPosition.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Integer Scaling", isOn: $integer)
            if size != 1 || position != ScreenPosition.center.rawValue || integer {
                Button("Reset Screen Size and Position") {
                    size = 1
                    position = ScreenPosition.center.rawValue
                    integer = false
                }
            }
        } header: {
            Text("Screen")
        } footer: {
            Text("Size shrinks the picture inside the space the controller skin leaves for it; Position moves it up or down there. Integer Scaling makes every game pixel the same whole number of screen pixels, so none look wider than others, at the cost of a little border. The DS and 3DS touch screens always fill their space, so your finger lands where the game expects.")
        }
    }
}

/// The TV effect choice for one console's section of Settings › Display.
struct TVEffectPicker: View {
    let platform: GamePlatform
    @AppStorage private var stored: String

    init(_ platform: GamePlatform) {
        self.platform = platform
        _stored = AppStorage(wrappedValue: DisplaySettings.tvEffect(for: platform).rawValue,
                             DisplaySettings.tvEffectKey(platform))
    }

    var body: some View {
        Picker("TV Effect", selection: $stored) {
            ForEach(TVEffect.allCases) { Text($0.title).tag($0.rawValue) }
        }
    }
}
