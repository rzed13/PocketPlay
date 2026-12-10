# PocketPlay

An iOS and iPadOS app that plays Game Boy, Game Boy Color, Game Boy Advance, Super NES, DS and 3DS
games that the user imports. "PocketPlay" is a working name.

The emulation core is [mGBA](https://mgba.io) 0.10.5 (Mozilla Public License 2.0),
with [SameBoy](https://sameboy.github.io) 1.0.5 (Expat) as an optional core for
Game Boy and Game Boy Color, and [bsnes](https://github.com/bsnes-emu/bsnes) v115
(GPLv3) for Super NES, [melonDS](https://melonds.kuribo64.net) 1.1 (GPLv3) for DS, and
[Azahar](https://azahar-emu.org) 2127.1 (GPLv3) for 3DS, all behind a small C wrapper in `EmuCore/`. The app is SwiftUI.

## Getting it running

You need a Mac with Xcode, plus Homebrew for three tools:

```sh
brew install cmake xcodegen rgbds
cd ~/Documents/PocketPlay
./scripts/setup.sh           # downloads mGBA 0.10.5, SameBoy 1.0.5, bsnes, melonDS and Azahar into Vendor/
./scripts/build-mgba.sh      # builds Vendor/mGBA.xcframework (a few minutes)
./scripts/build-sameboy.sh   # builds Vendor/SameBoy.xcframework and its boot ROMs
./scripts/build-bsnes.sh     # builds Vendor/bsnes.xcframework
./scripts/build-melonds.sh   # builds Vendor/melonDS.xcframework
./scripts/build-azahar.sh    # builds Vendor/Azahar.xcframework (long: about half an hour)
xcodegen generate         # creates PocketPlay.xcodeproj from project.yml
open PocketPlay.xcodeproj
```

In Xcode, pick your team under Signing & Capabilities, choose a simulator or
your iPhone, and press Run. Then tap **+** and import a `.gb`, `.gbc`, `.gba`, `.sfc`, `.smc`, `.nds`, `.3ds`, `.cci`, `.cxi`, `.cia` or `.3dsx`
file you own (put it in iCloud Drive or On My iPhone first).

The bundle IDs (`com.pocketplayw5k99ft74j.*`) and the signing team are set in
`project.yml`; to build under your own team, change `DEVELOPMENT_TEAM`,
`bundleIdPrefix` and `PRODUCT_BUNDLE_IDENTIFIER` there, and the game file type IDs in
`Info.plist` and `Game.swift` to match.

## Layout

| Path | What it is |
| --- | --- |
| `EmuCore/` | C API over the cores (load a game, run a frame, video, audio, save states) and our own audio resampler |
| `PocketPlay/Library/` | Imported games (in the Files app's PocketPlay folder), their states and box art |
| `PocketPlay/Sync/` | Sync of games, saves and states through iCloud Drive or Google Drive |
| `PocketPlay/Emulation/` | Frame loop thread, audio output, save-state slots |
| `PocketPlay/Input/` | Pressed-button state, game controllers and keyboards |
| `PocketPlay/Views/` | Library, game screen, touch controls, save states, acknowledgements |
| `Vendor/mgba/` | Unmodified mGBA source (fetched by `setup.sh`, not committed) |
| `Vendor/SameBoy/` | Unmodified SameBoy `Core/` and `BootROMs/` (fetched by `setup.sh`, not committed) |
| `Vendor/bsnes/` | Unmodified bsnes emulator, libco and nall (fetched by `setup.sh`, not committed) |
| `EmuCore/snes/` | Our bsnes frontend and its replacement sound boot program |
| `Vendor/melonDS/` | Unmodified melonDS core, Teakra and libslirp (fetched by `setup.sh`, not committed) |
| `EmuCore/nds/` | Our melonDS frontend: generated firmware, files, threads and Wi-Fi |
| `Vendor/azahar/` | Azahar's release source, patched by `scripts/patches/azahar-2127.1.patch` (fetched by `setup.sh`, not committed) |
| `EmuCore/n3ds/` | Our Azahar frontend: frames, sound, buttons, circle pad, touch, saves and states |
| `ds-wfc-servers.json` | The DS online servers offered in Settings; the app fetches it from this repository once a day (it has the same list built in) |

## What it does

- Import games from the Files app or "Open in…", with a grid library you can filter, rename and delete from
- Game Boy, Game Boy Color and Game Boy Advance through mGBA, with its built-in BIOS replacement (no BIOS file needed)
- Super NES through bsnes, with PocketPlay's own sound boot program (no system files needed). Games with extra chips that need firmware run when the firmware is appended to the game file
- DS through melonDS's interpreter, with its free BIOS replacement and generated firmware (no system files needed). Both screens show stacked, and the lower one takes touches
- 3DS through Azahar's FastInterp interpreter and its Vulkan renderer (on Metal through MoltenVK), with a circle pad on the touch controls. No console keys or system files are included, so only games that aren't encrypted open; this core is demanding, and many games run below full speed on today's iPhones
- Battery saves, written by the core next to each game
- Touch controls laid out for portrait and landscape, with haptics; L/R for GBA, SNES, DS and 3DS games
- MFi, Xbox and PlayStation controllers and hardware keyboards (touch controls hide when a controller is connected)
- Fast forward (2x and 4x), slow motion, rewind, mute, restart, cheats, screenshots and clip recording
- Edit Layout: move and resize the on-screen buttons for each console and orientation
- Box art found from each game's checksum, header or title
- As many named save states as you like, with thumbnails, quick save and quick load, plus an automatic resume slot when you leave a game or the app goes to the background
- Games, saves and states are kept privately under each game's SHA-1 (as Delta does), so a file's name never decides which game it belongs to. The Files app shows them under readable names in PocketPlay › ROMs, Saves and States (hard links, no extra space); deleting there deletes nothing. Games dropped into ROMs and saves dropped anywhere in Saves (a copied cloud folder too) are imported, and a save is never put over a different one without asking
- Sync through iCloud Drive or Google Drive, in versioned records: each game, its battery save and each state. A file missing on a device is fetched, never deleted from the cloud; a device that never synced a game fetches its save or asks, never sends over it; a blank save counts as none; a game's newest save is fetched before it starts. A game changed on two devices waits for you to choose. The cloud keeps each record's last 5 versions
- Game sync (off until turned on in Settings › Save Sync): the player's own game files go to their own devices through the same account, matched by SHA-1, on Wi-Fi unless mobile data is allowed. Deleting a game or a state deletes it on every device; Games in the Cloud › Recently Deleted brings it back for 30 days. There's no catalog of games and nothing is shared between people
- Link cable for Game Boy, Game Boy Color and GBA games: two games on one phone, or two nearby phones linked wirelessly (MultipeerConnectivity, no internet needed)
- Soundtrack player for game music files (.gbs, .gsf/.minigsf and .spc)
- Cartridge hardware through the phone: tilt and gyro sensors (CoreMotion), rumble cartridges and the DS Rumble Pak (Core Haptics, or a controller's haptics), and the DS microphone (off until turned on; a hold-to-blow button otherwise)
- Battery Saver: in Low Power Mode, 3DS games open at their own resolution and fast forward stops at 2x
- A short user guide on first launch, and in Settings › User Guide
- DS online play through community-run servers (Wiimmfi, WiiLink WFC, AltWFC or an address you enter)
- Acknowledgements screen with the mGBA credit, MPL 2.0 text and a link to the exact source version

## App Store rules this follows (Guideline 4.7)

- No games, BIOS or system files are included; users bring their own.
- No JIT or downloaded code. The cores run as interpreters (bsnes uses static, pre-compiled co-routines; melonDS and Azahar are built without their JITs), which is fine on iPhone.
- No Nintendo names or artwork in the app's name, icon or screenshots. Platform labels in the library use "GB", "GBC", "GBA", "SNES", "DS" and "3DS".

## Licences

PocketPlay is free software under the GNU General Public License, version 3
or (at your option) any later version: Copyright (C) 2026 rzed13. See
`LICENSE` and `COPYING`. Third-party parts keep their own licences, all of which
are compatible with the GPL; see `THIRD_PARTY_NOTICES.md`.

mGBA is MPL 2.0 and is used unmodified from `Vendor/mgba`. Any change to an
mGBA file must also be published under MPL 2.0.

mGBA normally bundles `blip_buf` (LGPL 2.1) for audio. PocketPlay doesn't ship it:
`scripts/build-mgba.sh` removes it from the built library and fails if any of it
remains, and the app supplies its own resampler with the same C interface in
`EmuCore/BandlimitedSynth.c`. The only other component built into mGBA is inih (BSD).
