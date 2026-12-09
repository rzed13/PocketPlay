// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

import SwiftUI

/// Who made PocketPlay, and the open-source software it includes.
struct CreditsView: View {
    enum Entry: Hashable { case emulationCore, sameBoy, bsnes, melonDS, azahar }
    /// A section to scroll to when the screen opens, e.g. from a core's details.
    var focus: Entry?

    /// The app's copyright owner, as in LICENSE.
    static let copyrightHolder = "rzed13"
    static let copyrightYear = "2026"
    /// PocketPlay's own source code (GPL-3.0-or-later).
    static let appSourceURL: URL? = URL(string: "https://github.com/rzed13/PocketPlay")

    // Keep in sync with MGBA_TAG in scripts/setup.sh.
    static let coreVersion = "0.10.5"
    static let coreSourceURL = URL(string: "https://github.com/mgba-emu/mgba/tree/0.10.5")!
    static var sameBoySourceURL: URL {
        URL(string: "https://github.com/LIJI32/SameBoy/tree/v\(EmulationCore.sameboy.version)")!
    }

    // Keep in sync with BSNES_COMMIT in scripts/setup.sh.
    static let bsnesSourceURL = URL(string: "https://github.com/bsnes-emu/bsnes/tree/4412031b8afb4f6b5d983ba1b72822dd9cdd3962")!
    static var azaharSourceURL: URL {
        URL(string: "https://github.com/azahar-emu/azahar/tree/\(EmulationCore.azahar.version)")!
    }

    static var melonDSSourceURL: URL {
        URL(string: "https://github.com/melonDS-emu/melonDS/tree/\(EmulationCore.melonDS.version)")!
    }

    @AppStorage(FoldDiagnostics.key) private var screenDetails = false
    @State private var versionTaps = 0

    var body: some View {
        ScrollViewReader { proxy in
        List {
            Section("PocketPlay") {
                LabeledContent("Developer", value: Self.copyrightHolder)
                // Seven taps on this screen turn Screen Details on or off.
                Button {
                    versionTaps += 1
                    guard versionTaps >= 7 else { return }
                    versionTaps = 0
                    screenDetails.toggle()
                    UINotificationFeedbackGenerator().notificationOccurred(.success)
                } label: {
                    LabeledContent("Version", value: Self.appVersion)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityHint("Tap seven times to show screen details over games")
                if screenDetails {
                    Text("Screen details on: a small panel shows over games. Tap Version seven times to turn it off.")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                }
                Text("Copyright © \(Self.copyrightYear) \(Self.copyrightHolder). PocketPlay is free software: you can redistribute it and/or modify it under the terms of the GNU General Public License, version 3 or (at your option) any later version. It comes with no warranty.")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                if let url = Self.appSourceURL {
                    Link("PocketPlay source code", destination: url)
                }
                NavigationLink("GNU General Public License v3") {
                    LicenseTextView(title: "GPL v3", file: "GPL-3.0")
                }
            }
            Section {
                Text("Play games you own. PocketPlay doesn't include any games or system software; add your own game files from the Files app.")
                    .font(.subheadline)
            }
            Section("Emulation Core") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("mGBA \(Self.coreVersion)").font(.headline)
                    Text("Copyright © Jeffrey Pfau and contributors. Licensed under the Mozilla Public License 2.0.")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: Self.coreSourceURL)
                NavigationLink("Mozilla Public License 2.0") {
                    LicenseTextView(title: "MPL 2.0", file: "mGBA-LICENSE")
                }
            }
            .id(Entry.emulationCore)
            Section("Optional GB / GBC Core") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("SameBoy \(EmulationCore.sameboy.version)").font(.headline)
                    Text("Copyright © 2015-2026 Lior Halphon. Licensed under the Expat (MIT) License. PocketPlay uses SameBoy's emulation core only.")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: Self.sameBoySourceURL)
                NavigationLink("Expat License") {
                    LicenseTextView(title: "SameBoy", file: "SameBoy-LICENSE")
                }
                Text("Boot ROMs: SameBoy's own open-source boot ROMs by Lior Halphon, assembled from its source under the same Expat License. They are not Nintendo's boot ROMs.")
                    .font(.subheadline)
            }
            .id(Entry.sameBoy)
            Section("SNES Core") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("bsnes \(EmulationCore.bsnes.version)").font(.headline)
                    Text("Copyright © 2004-2020 byuu and the bsnes team. Licensed under the GNU General Public License v3 or later. Includes libco and nall (ISC License, byuu) and, for the Super Game Boy, a copy of SameBoy's core (Expat License, Lior Halphon).")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: Self.bsnesSourceURL)
                NavigationLink("bsnes license notes") {
                    LicenseTextView(title: "bsnes", file: "bsnes-LICENSE")
                }
                Text("Sound boot program: PocketPlay's own, written from the public description of how games upload their sound code. It is not the console's boot ROM.")
                    .font(.subheadline)
            }
            .id(Entry.bsnes)
            Section("DS Core") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("melonDS \(EmulationCore.melonDS.version)").font(.headline)
                    Text("Copyright © 2016-2025 the melonDS team. Licensed under the GNU General Public License v3 or later. Includes its BIOS replacement (BSD 2-Clause, Gilead Kutnick), Teakra (MIT), libslirp (BSD 3-Clause and MIT), FatFs (ChaN), xxHash (BSD 2-Clause), tiny-AES-c (Unlicense), a public-domain SHA-1 and blip_buf (LGPL 2.1 or later, Shay Green).")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: Self.melonDSSourceURL)
                NavigationLink("melonDS license notes") {
                    LicenseTextView(title: "melonDS", file: "melonDS-NOTICES")
                }
                Text("No console BIOS or firmware is included. DS games start directly, and the console's settings memory is built by the app.")
                    .font(.subheadline)
            }
            .id(Entry.melonDS)
            Section("SNES Music") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("snes_spc (Game_Music_Emu 0.6.6)").font(.headline)
                    Text("Copyright © 2004-2007 Shay Green. Licensed under the GNU Lesser General Public License v2.1 or later. Plays .spc files in the soundtrack player, unmodified.")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: URL(string: "https://github.com/libgme/game-music-emu/tree/0.6.6")!)
                NavigationLink("GNU LGPL 2.1") {
                    LicenseTextView(title: "snes_spc", file: "snes_spc-LICENSE")
                }
            }
            Section("3DS Core") {
                VStack(alignment: .leading, spacing: 6) {
                    Text("Azahar \(EmulationCore.azahar.version)").font(.headline)
                    Text("Copyright © 2014-2026 the Citra and Azahar Emulator Projects. Licensed under the GNU General Public License v3 or later. Uses MoltenVK (Apache 2.0, The Brenwill Workshop and Khronos Group) and the libraries listed in its license notes.")
                        .font(.subheadline)
                }
                Link("Source code for this version", destination: Self.azaharSourceURL)
                NavigationLink("Azahar license notes") {
                    LicenseTextView(title: "Azahar", file: "Azahar-NOTICES")
                }
                Text("PocketPlay's changes to Azahar are in scripts/patches in the PocketPlay source. No console keys, system files or firmware are included.")
                    .font(.subheadline)
            }
            .id(Entry.azahar)
            Section("Components Included With mGBA") {
                NavigationLink("inih, by Ben Hoyt (BSD 3-Clause)") {
                    LicenseTextView(title: "inih", file: "inih-LICENSE")
                }
                Text("CRC-32 routine by Gary S. Brown (free to use without restriction). MurmurHash3 by Austin Appleby (public domain). LZMA SDK 19.00 by Igor Pavlov (public domain), used to open .7z archives.")
                    .font(.subheadline)
            }
            Section("Box Art") {
                Text("Box art isn't included with the app. PocketPlay looks games up in the No-Intro lists from the libretro-database project and downloads matching images from libretro-thumbnails. Artwork belongs to its respective owners. You can replace or remove it from a game's menu in the library.")
                    .font(.subheadline)
                Link("libretro-database", destination: URL(string: "https://github.com/libretro/libretro-database")!)
                Link("libretro-thumbnails", destination: URL(string: "https://github.com/libretro-thumbnails/libretro-thumbnails")!)
            }
        }
        .onAppear {
            versionTaps = 0
            if let focus { proxy.scrollTo(focus, anchor: .top) }
        }
        }
        .navigationTitle("Credits")
        .navigationBarTitleDisplayMode(.inline)
    }

    static var appVersion: String {
        let info = Bundle.main.infoDictionary
        return info?["CFBundleShortVersionString"] as? String ?? "?"
    }
}
