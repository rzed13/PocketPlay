// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import EmuCore
import Foundation

/// Settings › Online Multiplayer › DS: which online-play (WFC) server DS games
/// reach. The DS's own Wi-Fi settings send every name lookup to the chosen
/// server's DNS address, which points a game's online features at that service.
enum DSOnline {
    struct Server: Identifiable, Equatable, Codable {
        let name: String
        let address: String
        /// What the service is, for the info button.
        let about: String
        let website: URL

        var id: String { address }
    }

    /// Community-run services that took over online play for DS games: the
    /// list last fetched from the project's repository, or the one built in.
    static var popular: [Server] { cachedList() ?? builtIn }

    /// Built-in list, used until a newer one has been fetched (and whenever
    /// that fails). Keep it the same as ds-wfc-servers.json in the repository.
    static let builtIn: [Server] = [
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

    /// Where an up-to-date list is published, so an address that changes doesn't need an app update.
    static let listURL = URL(string: "https://raw.githubusercontent.com/rzed13/PocketPlay/main/ds-wfc-servers.json")!
    private static let lastFetchKey = "dsOnline.listFetched"

    /// The first server is used unless the player picks another.
    static var defaultAddress: String { popular[0].address }
    static let serverKey = "dsOnline.server"

    /// The DNS address in use: the chosen one, or the first popular one (Wiimmfi).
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

    // MARK: Fetched list

    private static var cacheURL: URL {
        let support = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        return support.appendingPathComponent("DS/wfc-servers.json")
    }

    /// A server list read from JSON, or nil unless it's a non-empty list in which
    /// every entry has a name and a usable IPv4 address and no address repeats.
    static func validList(from data: Data) -> [Server]? {
        guard let servers = try? JSONDecoder().decode([Server].self, from: data), !servers.isEmpty,
              servers.allSatisfy({ !$0.name.trimmingCharacters(in: .whitespaces).isEmpty && parse($0.address) != nil
                  && $0.address == $0.address.trimmingCharacters(in: .whitespaces) }),
              Set(servers.map(\.address)).count == servers.count else { return nil }
        return servers
    }

    private static func cachedList() -> [Server]? {
        (try? Data(contentsOf: cacheURL)).flatMap(validList)
    }

    /// Fetches the published list at most once a day and keeps it if it's valid.
    /// On any failure the list stays as it was (the built-in one at first).
    static func refreshList(defaults: UserDefaults = .standard, now: Date = Date()) async {
        if let last = defaults.object(forKey: lastFetchKey) as? Date, now.timeIntervalSince(last) < 24 * 3600 { return }
        defaults.set(now, forKey: lastFetchKey)
        var request = URLRequest(url: listURL, timeoutInterval: 15)
        request.cachePolicy = .reloadIgnoringLocalCacheData
        guard let (data, response) = try? await URLSession.shared.data(for: request),
              (response as? HTTPURLResponse)?.statusCode == 200, validList(from: data) != nil else { return }
        try? FileManager.default.createDirectory(at: cacheURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? data.write(to: cacheURL, options: .atomic)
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
