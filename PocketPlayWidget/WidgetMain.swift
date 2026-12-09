// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI
import WidgetKit

/// Apart from the views, so the tests can draw them (PocketPlayWidget.swift is built into the tests too).
@main
struct PocketPlayWidgets: WidgetBundle {
    var body: some Widget { ContinuePlayingWidget() }
}
