// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import UIKit

/// The phone's battery, as the skins' power and charge lights show it.
struct BatteryStatus: Equatable {
    enum Charge: Equatable { case unplugged, charging, full }
    var charge: Charge
    /// Low (20% or less) and not plugged in: the power light goes red.
    var isLow: Bool

    /// Set by the tests to draw a given state.
    static var override: BatteryStatus?

    static var current: BatteryStatus {
        if let override { return override }
        let device = UIDevice.current
        return from(state: device.batteryState, level: device.batteryLevel)
    }

    static func from(state: UIDevice.BatteryState, level: Float) -> BatteryStatus {
        switch state {
        case .charging: return BatteryStatus(charge: .charging, isLow: false)
        case .full: return BatteryStatus(charge: .full, isLow: false)
        // Unknown (the simulator, or before the first reading) counts as unplugged.
        default: return BatteryStatus(charge: .unplugged, isLow: level >= 0 && level <= 0.2)
        }
    }

    static func startMonitoring() {
        if !UIDevice.current.isBatteryMonitoringEnabled { UIDevice.current.isBatteryMonitoringEnabled = true }
    }

    /// The charge light: amber while charging, green when full, off unplugged.
    var chargeColor: UIColor? {
        switch charge {
        case .charging: return UIColor(red: 1.0, green: 0.58, blue: 0.1, alpha: 1)
        case .full: return UIColor(red: 0.3, green: 0.88, blue: 0.35, alpha: 1)
        case .unplugged: return nil
        }
    }
}
