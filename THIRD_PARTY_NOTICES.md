# Third-party notices

PocketPlay's own code is licensed under GPL-3.0-or-later (see `LICENSE`). It
includes or downloads the following third-party material, each under its own
terms. Every licence below is compatible with GPL-3.0-or-later.

## Included in the app

### mGBA 0.10.5
- Copyright © Jeffrey Pfau and contributors
- Licence: Mozilla Public License 2.0, full text in
  `PocketPlay/Resources/mGBA-LICENSE.txt` and in the app under Settings > Credits
- Source: https://github.com/mgba-emu/mgba/tree/0.10.5
- Built unmodified from `Vendor/mgba`. MPL 2.0 is file-level copyleft: any change
  to an mGBA file must be published under MPL 2.0. PocketPlay's own files are
  under GPL-3.0-or-later, which MPL 2.0 allows (mGBA is not marked
  "Incompatible With Secondary Licenses").
- PocketPlay removes mGBA's bundled `blip_buf` (LGPL 2.1) from the built library
  and supplies its own resampler (`EmuCore/BandlimitedSynth.c`).

### SameBoy 1.0.5 (optional Game Boy / Game Boy Color core)
- Copyright © 2015-2026 Lior Halphon
- Licence: Expat (MIT), full text in `PocketPlay/Resources/SameBoy-LICENSE.txt`
  and in the app under Settings > Credits
- Source: https://github.com/LIJI32/SameBoy/tree/v1.0.5
- Only `Core/` and `BootROMs/` are used, built unmodified by
  `scripts/build-sameboy.sh`. SameBoy's `iOS/` and `HexFiend/` folders are under
  different terms and are never downloaded or used.
- Boot ROMs: SameBoy's own open-source boot ROMs (`dmg_boot`, `cgb_boot` and
  others), assembled from `BootROMs/` with rgbds and bundled in
  `PocketPlay/Resources/BootROMs`. They are not Nintendo's boot ROMs.

### bsnes v115 (Super NES core)
- Copyright © 2004-2020 byuu and the bsnes team
- Licence: GNU General Public License v3 or later, full text in
  `PocketPlay/Resources/GPL-3.0.txt`; bsnes's own licence file is
  `PocketPlay/Resources/bsnes-LICENSE.txt`. Both are in the app under
  Settings > Credits.
- Source: https://github.com/bsnes-emu/bsnes/tree/4412031b8afb4f6b5d983ba1b72822dd9cdd3962
- Only `bsnes/emulator`, `bsnes/sfc`, `bsnes/processor`, `bsnes/heuristics`,
  `bsnes/gb/Core`, `libco`, `nall` and the board list are downloaded, by
  `scripts/setup.sh`, and built unmodified by `scripts/build-bsnes.sh`.
  PocketPlay's frontend for it is `EmuCore/snes/EmuCoreSNES.cpp`.
- No JIT: libco's arm64 switcher is static code in the app's text section.
- bsnes's sound-processor boot program (`ipl.rom`) is never downloaded or
  bundled. PocketPlay supplies its own 64-byte replacement written from the
  documented upload protocol, in `EmuCore/snes/ipl.h`.
- **libco** and **nall**, Copyright © 2006-2020 byuu et al. ISC licence (text
  in `bsnes-LICENSE.txt`).
- **SameBoy core, as copied into bsnes** (used for Super Game Boy games),
  Copyright © 2015-2025 Lior Halphon. Expat licence (text in
  `SameBoy-LICENSE.txt`). Its symbols are kept private so they don't clash
  with the separate SameBoy core above.

### melonDS 1.1 (DS core)
- Copyright © 2016-2025 the melonDS team
- Licence: GNU General Public License v3 or later, full text in
  `PocketPlay/Resources/GPL-3.0.txt`. The notices of everything built into it
  are in `PocketPlay/Resources/melonDS-NOTICES.txt`, shown under Settings > Credits.
- Source: https://github.com/melonDS-emu/melonDS/tree/1.1
- Downloaded by `scripts/setup.sh` without its frontend, JIT, OpenGL and
  debugger, and built unmodified by `scripts/build-melonds.sh`: interpreter and
  software renderer only. PocketPlay's frontend for it is `EmuCore/nds/EmuCoreNDS.cpp`.
- No DS BIOS or firmware is downloaded or bundled: melonDS's own FreeBIOS runs,
  and PocketPlay generates the firmware settings on the device.
- Built in as part of melonDS (texts in `melonDS-NOTICES.txt`):
  **FreeBIOS**, © 2013 Gilead Kutnick, BSD 2-Clause;
  **Teakra**, © 2018 Weiyi Wang, MIT;
  **libslirp**, © 1995-1996 Danny Gasparovski and others, BSD 3-Clause and MIT;
  **FatFs**, © ChaN, its own BSD-style licence;
  **xxHash**, © Yann Collet, BSD 2-Clause;
  **SHA-1** by Steve Reid, public domain;
  **tiny-AES-c**, The Unlicense;
  **blip_buf**, © 2003-2009 Shay Green, LGPL 2.1 or later.

### snes_spc, from Game_Music_Emu 0.6.6 (SNES music in the soundtrack player)
- Copyright © 2004-2007 Shay Green
- Licence: GNU Lesser General Public License v2.1 or later, full text in
  `PocketPlay/Resources/snes_spc-LICENSE.txt` and in the app under
  Settings > Credits
- Source: https://github.com/libgme/game-music-emu/tree/0.6.6
- Only the SPC-700 and S-DSP emulator files (`Snes_Spc`, `Spc_Cpu`, `Spc_Dsp`,
  `Spc_Filter` and the `blargg_*` headers) are used, fetched by
  `scripts/setup.sh` into `Vendor/snes_spc` and compiled unmodified into the
  app. PocketPlay's own code that drives it is `EmuCore/SPCPlayer.cpp`.
  Because PocketPlay's complete source is published under GPL-3.0-or-later,
  you can rebuild the app with a changed copy of snes_spc.

### Azahar 2127.1 (3DS core)
- Copyright © 2014-2026 the Citra Emulator Project and the Azahar Emulator Project
- Licence: GNU General Public License v3 or later (some files GPL v2 or later),
  full text in `PocketPlay/Resources/GPL-3.0.txt`. The notices of everything
  built into it are in `PocketPlay/Resources/Azahar-NOTICES.txt`, shown under
  Settings > Credits.
- Source: https://github.com/azahar-emu/azahar/releases/tag/2127.1
  (`azahar-unified-source-2127.1.tar.xz`, downloaded and checked by `scripts/setup.sh`).
- Built by `scripts/build-azahar.sh` with PocketPlay's changes in
  `scripts/patches/azahar-2127.1.patch`: the JITs (dynarmic and the shader JIT)
  are left out so the FastInterp interpreter runs, sound goes to the app, and
  frames are read back instead of shown in a window. PocketPlay's frontend for
  it is `EmuCore/n3ds/EmuCore3DS.mm`.
- No console keys, system files or firmware are downloaded or bundled
  (`ENABLE_BUILTIN_KEYBLOB=OFF`), so only games that aren't encrypted open.
- Built in as part of Azahar (texts in `Azahar-NOTICES.txt`):
  **MoltenVK**, © The Brenwill Workshop and the Khronos Group, Apache 2.0
  (downloaded from KhronosGroup's release by Azahar's build);
  **Boost**, Boost Software License; **Crypto++**, Boost Software License;
  **LibreSSL**, OpenSSL and ISC licences; **FAAD2**, © Nero AG, GPL v2 or later;
  **Teakra**, MIT; **ENet**, MIT; **{fmt}**, MIT; **microtar**, MIT;
  **lodepng**, zlib; **SoundTouch**, LGPL 2.1; **xxHash**, BSD 2-Clause;
  **Zstandard**, BSD 3-Clause; **sirit**, BSD 3-Clause; **glslang**, BSD 3-Clause
  and others; **SPIRV-Tools**, Apache 2.0; **SPIRV-Headers**, MIT;
  **Vulkan-Headers**, Apache 2.0; **Vulkan Memory Allocator**, MIT;
  **nihstro**, BSD 3-Clause; **libyuv**, BSD 3-Clause; **dds-ktx**, BSD 2-Clause;
  **inih**, BSD 3-Clause; **JSON for Modern C++**, MIT; **cpp-httplib**, MIT;
  and open-source replacements for the system font and word list.

### Components built in as part of mGBA
- **inih**, Copyright © 2009 Ben Hoyt. BSD 3-Clause licence, full text in
  `PocketPlay/Resources/inih-LICENSE.txt`.
- **CRC-32 routine**, Copyright © 1986 Gary S. Brown. "You may use this program,
  or code or tables extracted from it, as desired without restriction."
- **MurmurHash3**, by Austin Appleby. Public domain.
- **LZMA SDK 19.00**, by Igor Pavlov. Public domain. PocketPlay uses its 7z
  reader (from mGBA's source tree) to import games from .7z archives.

## Downloaded at runtime, not included

### Box art
- Game lists from libretro-database (https://github.com/libretro/libretro-database),
  using the No-Intro DAT files.
- Images from libretro-thumbnails (https://github.com/libretro-thumbnails/libretro-thumbnails).
- Artwork belongs to its respective owners and is fetched on the user's device
  only for games the user adds.

## Apple and Google services
iCloud Drive and Google Drive save sync use Apple's and Google's public APIs and
are subject to those services' terms. No third-party SDKs are bundled.
