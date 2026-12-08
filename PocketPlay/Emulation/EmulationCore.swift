// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// An emulation core the app can run games with.
enum EmulationCore: String, CaseIterable, Identifiable {
    case mgba
    case sameboy
    case bsnes
    case melonDS
    case azahar

    var id: String { rawValue }

    var kind: EmuCoreKind {
        switch self {
        case .mgba: return EmuCoreMGBA
        case .sameboy: return EmuCoreSameBoy
        case .bsnes: return EmuCoreBSNES
        case .melonDS: return EmuCoreMelonDS
        case .azahar: return EmuCoreAzahar
        }
    }

    init(kind: EmuCoreKind) {
        switch kind {
        case EmuCoreSameBoy: self = .sameboy
        case EmuCoreBSNES: self = .bsnes
        case EmuCoreMelonDS: self = .melonDS
        case EmuCoreAzahar: self = .azahar
        default: self = .mgba
        }
    }

    var name: String { String(cString: emu_core_name(kind)) }
    var version: String { String(cString: emu_core_version(kind)) }

    /// What save states record, e.g. "mGBA 0.10.5".
    var stamp: CoreStamp { CoreStamp(name: name, version: version) }

    /// Systems this core can run.
    var platforms: [GamePlatform] {
        switch self {
        case .mgba: return [.gb, .gbc, .gba]
        case .sameboy: return [.gb, .gbc]
        case .bsnes: return [.snes]
        case .melonDS: return [.nds]
        case .azahar: return [.n3ds]
        }
    }

    /// Folder of SameBoy's boot ROMs inside the app.
    static var bootROMFolder: URL? {
        Bundle.main.url(forResource: "BootROMs", withExtension: nil)
    }
}

/// The core and version a save state was made with.
struct CoreStamp: Equatable {
    let name: String
    let version: String

    var description: String { "\(name) \(version)" }

    /// Reads a state's sidecar: {"coreName", "coreVersion"}, or the older
    /// {"core": "mGBA 0.10.5"} written before cores could be switched.
    init?(sidecar data: Data) {
        guard let info = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        if let name = info["coreName"] as? String, let version = info["coreVersion"] as? String {
            self.init(name: name, version: version)
        } else if let core = info["core"] as? String {
            let parts = core.split(separator: " ")
            guard parts.count >= 2 else { return nil }
            self.init(name: parts.dropLast().joined(separator: " "), version: String(parts.last!))
        } else {
            return nil
        }
    }

    init(name: String, version: String) {
        self.name = name
        self.version = version
    }

    var sidecar: Data? {
        try? JSONSerialization.data(withJSONObject: ["core": description, "coreName": name, "coreVersion": version],
                                    options: [.sortedKeys])
    }
}

/// Settings › Cores: which core runs Game Boy and Game Boy Color games.
/// Every other system has one core: GBA mGBA, SNES bsnes, DS melonDS, 3DS Azahar.
enum CoreSetting {
    static func key(for platform: GamePlatform) -> String { "core.\(platform.rawValue)" }

    static func core(for platform: GamePlatform, defaults: UserDefaults = .standard) -> EmulationCore {
        if platform == .gba { return .mgba }
        let cores = EmulationCore.allCases.filter { $0.platforms.contains(platform) }
        if cores.count == 1 { return cores[0] }
        guard let raw = defaults.string(forKey: key(for: platform)),
              let core = EmulationCore(rawValue: raw),
              core.platforms.contains(platform) else { return .mgba }
        return core
    }

    static func set(_ core: EmulationCore, for platform: GamePlatform, defaults: UserDefaults = .standard) {
        guard core.platforms.contains(platform) else { return }
        defaults.set(core.rawValue, forKey: key(for: platform))
    }
}
