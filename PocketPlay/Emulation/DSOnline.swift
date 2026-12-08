// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// Settings › Online Multiplayer › DS: which online-play (WFC) server DS games
/// reach. The DS's own Wi-Fi settings send every name lookup to the chosen
/// server's DNS address, which points a game's online features at that service.
enum DSOnline {
    struct Server: Identifiable, Equatable {
        let name: String
        let address: String
        /// What the service is, for the info button.
        let about: String
        let website: URL

        var id: String { address }
    }

    /// Community-run services that took over online play for DS games.
    static let popular: [Server] = [
        // This address is the WiiLink team's DNS; for DS games it sends logins to Wiimmfi's
        // servers (checked: it answers nas.nintendowifi.net with Wiimmfi's 178.62.43.212).
        Server(name: "Wiimmfi", address: "167.235.229.36",
               about: "The longest-running service, with the most supported games and players.",
               website: URL(string: "https://wiimmfi.de")!),
        Server(name: "WiiLink WFC", address: "5.161.56.11",
               about: "A newer service from the WiiLink team, run separately from Wiimmfi.",
               website: URL(string: "https://wfc.wiilink.ca")!),
        Server(name: "AltWFC", address: "172.104.88.237",
               about: "An independent service built on the open-source AltWFC server.",
               website: URL(string: "https://github.com/barronwaffles/dwc_network_server_emulator")!),
    ]

    static let defaultAddress = popular[0].address
    static let serverKey = "dsOnline.server"

    /// The DNS address in use: the chosen one, or Wiimmfi's.
    static func serverAddress(defaults: UserDefaults = .standard) -> String {
        if let saved = defaults.string(forKey: serverKey), parse(saved) != nil { return saved }
        return defaultAddress
    }

    static func setServerAddress(_ address: String?, defaults: UserDefaults = .standard) {
        if let address { defaults.set(address, forKey: serverKey) } else { defaults.removeObject(forKey: serverKey) }
    }

    /// The popular server with this address, if it's one of them.
    static func server(at address: String) -> Server? { popular.first { $0.address == address } }

    /// "a.b.c.d" as four bytes, high byte first; nil unless it's a usable IPv4
    /// address (not 0.x, multicast, broadcast or loopback).
    static func parse(_ text: String) -> UInt32? {
        let parts = text.trimmingCharacters(in: .whitespaces).split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count == 4 else { return nil }
        var value: UInt32 = 0
        for part in parts {
            guard (1...3).contains(part.count), part.allSatisfy(\.isASCII), part.allSatisfy(\.isNumber),
                  let byte = UInt32(part), byte <= 255 else { return nil }
            if part.count > 1 && part.first == "0" { return nil }
            value = value << 8 | byte
        }
        let first = value >> 24
        guard first != 0, first != 127, first < 224 else { return nil }
        return value
    }

    /// The console's built firmware (its owner settings, Wi-Fi settings and
    /// the ID online services gave it). Never a real console's firmware.
    static var firmwareURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        let folder = support.appendingPathComponent("DS", isDirectory: true)
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        return folder.appendingPathComponent("firmware.bin")
    }

    /// Hands the settings to the core; call before starting a DS game.
    static func applyToNextGame(defaults: UserDefaults = .standard) {
        let dns = parse(serverAddress(defaults: defaults)) ?? 0
        emu_set_ds_options(firmwareURL.path, dns, true)
    }

    /// Back to Wiimmfi, and the IDs games registered online forgotten (each
    /// game asks for a new one the next time it connects).
    @discardableResult
    static func reset(defaults: UserDefaults = .standard) -> Bool {
        setServerAddress(nil, defaults: defaults)
        return emu_ds_reset_online_settings(firmwareURL.path)
    }
}
