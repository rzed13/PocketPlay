// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Settings › Display › Screen: where the picture sits when there's room to spare.
struct ScreenFitSettingsSection: View {
    @AppStorage(ScreenFit.positionKey) private var position = ScreenPosition.center.rawValue
    @AppStorage(StretchSetting.key) private var stretch = false
    @AppStorage(DSScreensSetting.key) private var dsScreens = DSScreensSetting.stacked.rawValue

    var body: some View {
        Section {
            Picker("Screen Position", selection: $position) {
                ForEach(ScreenPosition.allCases) { Text($0.title).tag($0.rawValue) }
            }
            Toggle("Stretch to Fill", isOn: $stretch)
            Picker("DS/3DS Screens", selection: $dsScreens) {
                ForEach(DSScreensSetting.allCases) { Text($0.title).tag($0.rawValue) }
            }
        } header: {
            Text("Screen")
        } footer: {
            Text("The picture is always as large as its shape fits. Position moves it up or down in any space left over. Stretch to Fill makes it fill the whole screen (clear of the camera) in Full-Screen and controller mode, changing its shape; skins and the DS and 3DS screens keep theirs. DS/3DS Screens sets how the two screens sit in Full-Screen sideways.")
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
