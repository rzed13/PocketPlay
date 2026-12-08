// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

import Foundation

/// Calls back when one setting's stored value changes, and not for any other
/// setting the app writes (UserDefaults only says that *something* changed).
/// The callback runs on the main thread. It stops when released.
final class SettingWatcher {
    private let key: String
    private let defaults: UserDefaults
    private var last: String?
    private var observer: NSObjectProtocol?

    init(key: String, defaults: UserDefaults = .standard, onChange: @escaping () -> Void) {
        self.key = key
        self.defaults = defaults
        last = defaults.string(forKey: key)
        observer = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification, object: defaults, queue: .main) { [weak self] _ in
            guard let self else { return }
            let value = self.defaults.string(forKey: self.key)
            guard value != self.last else { return }
            self.last = value
            onChange()
        }
    }

    deinit {
        if let observer { NotificationCenter.default.removeObserver(observer) }
    }
}
