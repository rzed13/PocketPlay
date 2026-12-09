#!/bin/bash
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# One-time setup: fetches the pinned mGBA, SameBoy, bsnes, melonDS, Azahar and snes_spc sources and
# checks for build tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MGBA_TAG="0.10.5"   # Keep in sync with CreditsView.swift
SAMEBOY_TAG="v1.0.5"
# bsnes has no recent release tags; this is master on 2026-12-02.
BSNES_COMMIT="4412031b8afb4f6b5d983ba1b72822dd9cdd3962"
MELONDS_TAG="1.1"    # Keep in sync with CreditsView.swift
AZAHAR_TAG="2127.1"
# snes_spc, blargg's SNES sound emulator (LGPL-2.1-or-later), from its maintained home in
# Game_Music_Emu. Keep in sync with CreditsView.swift and THIRD_PARTY_NOTICES.md.
GME_TAG="0.6.6"
GME_SHA256="26cc300d0259b694fa228502a51e5cda9c9897d6a82389fb93ce7a261511708d"
AZAHAR_SHA256="09e50e7a9e4ed843cb3425cc484b65209d61e5ffd22d68577ce07707580adca5"

for tool in cmake xcodegen git; do
    if ! command -v "$tool" >/dev/null; then
        echo "Missing $tool. Install it with: brew install $tool" >&2
        exit 1
    fi
done

if [ ! -d "$ROOT/Vendor/mgba/.git" ]; then
    echo "==> Fetching mGBA $MGBA_TAG"
    git clone --depth 1 --branch "$MGBA_TAG" https://github.com/mgba-emu/mgba.git "$ROOT/Vendor/mgba"
fi

# snes_spc (the SPC music player): only its own files, unmodified, and the
# licence. The rest of Game_Music_Emu isn't needed.
if [ ! -f "$ROOT/Vendor/snes_spc/Snes_Spc.cpp" ]; then
    echo "==> Fetching snes_spc (Game_Music_Emu $GME_TAG)"
    tmp="$(mktemp -d)"
    curl -fL --retry 3 -o "$tmp/gme.tar.gz" \
        "https://codeload.github.com/libgme/game-music-emu/tar.gz/refs/tags/$GME_TAG"
    echo "$GME_SHA256  $tmp/gme.tar.gz" | shasum -a 256 -c -
    mkdir -p "$ROOT/Vendor/snes_spc"
    top="game-music-emu-$GME_TAG"
    tar -xzf "$tmp/gme.tar.gz" -C "$ROOT/Vendor/snes_spc" --strip-components 2 \
        "$top/gme/Snes_Spc.cpp" "$top/gme/Snes_Spc.h" "$top/gme/Spc_Cpu.cpp" "$top/gme/Spc_Cpu.h" \
        "$top/gme/Spc_Dsp.cpp" "$top/gme/Spc_Dsp.h" "$top/gme/Spc_Filter.cpp" "$top/gme/Spc_Filter.h" \
        "$top/gme/blargg_common.h" "$top/gme/blargg_config.h" "$top/gme/blargg_endian.h" "$top/gme/blargg_source.h"
    tar -xzf "$tmp/gme.tar.gz" -C "$ROOT/Vendor/snes_spc" --strip-components 1 "$top/license.txt" "$top/readme.txt"
    rm -rf "$tmp"
fi

# SameBoy: only Core/ and BootROMs/ (Expat licence) are kept. Its iOS/ and
# HexFiend/ folders are under other terms and its other frontends aren't
# needed, so they are never extracted.
if [ ! -f "$ROOT/Vendor/SameBoy/Core/gb.c" ]; then
    echo "==> Fetching SameBoy $SAMEBOY_TAG"
    tmp="$(mktemp -d)"
    curl -fL --retry 3 -o "$tmp/sameboy.tar.gz" \
        "https://codeload.github.com/LIJI32/SameBoy/tar.gz/refs/tags/$SAMEBOY_TAG"
    mkdir -p "$ROOT/Vendor/SameBoy"
    tar -xzf "$tmp/sameboy.tar.gz" -C "$ROOT/Vendor/SameBoy" --strip-components 1 \
        "SameBoy-${SAMEBOY_TAG#v}/Core" "SameBoy-${SAMEBOY_TAG#v}/BootROMs" \
        "SameBoy-${SAMEBOY_TAG#v}/LICENSE" "SameBoy-${SAMEBOY_TAG#v}/version.mk" \
        "SameBoy-${SAMEBOY_TAG#v}/README.md"
    rm -rf "$tmp"
fi

# bsnes (GPL-3.0-or-later): only the Super Famicom emulator, its CPU cores,
# libco and nall (ISC), the cartridge heuristics and board database, and the
# Super Game Boy's Game Boy core (Expat) are kept. Its frontends are never
# extracted, and neither is ipl.rom: that 64-byte sound-CPU boot ROM is
# Sony's, so PocketPlay ships its own replacement (EmuCore/snes/ipl.h).
if [ ! -f "$ROOT/Vendor/bsnes/bsnes/sfc/sfc.hpp" ]; then
    echo "==> Fetching bsnes ${BSNES_COMMIT:0:7}"
    tmp="$(mktemp -d)"
    curl -fL --retry 3 -o "$tmp/bsnes.tar.gz" \
        "https://codeload.github.com/bsnes-emu/bsnes/tar.gz/$BSNES_COMMIT"
    mkdir -p "$ROOT/Vendor/bsnes"
    top="bsnes-$BSNES_COMMIT"
    tar -xzf "$tmp/bsnes.tar.gz" -C "$ROOT/Vendor/bsnes" --strip-components 1 \
        "$top/LICENSE.txt" "$top/GPLv3.txt" "$top/CREDITS.md" "$top/libco" "$top/nall" \
        "$top/bsnes/emulator" "$top/bsnes/sfc" "$top/bsnes/processor" "$top/bsnes/heuristics" \
        "$top/bsnes/gb/Core" "$top/bsnes/gb/LICENSE" "$top/bsnes/gb/version.mk" \
        "$top/bsnes/target-bsnes/resource/system/boards.bml"
    echo "$BSNES_COMMIT" > "$ROOT/Vendor/bsnes/COMMIT"
    rm -rf "$tmp"
fi

# melonDS (GPL-3.0-or-later): the emulator in src/, with the libraries it
# bundles (teakra, fatfs, libslirp and others, each under its own licence).
# Its desktop frontend, its JIT recompilers and its OpenGL renderers are never
# extracted (only the JIT's headers, whose stubs the core includes): PocketPlay runs the interpreter and the software renderer only.
if [ ! -f "$ROOT/Vendor/melonDS/src/NDS.cpp" ]; then
    echo "==> Fetching melonDS $MELONDS_TAG"
    tmp="$(mktemp -d)"
    curl -fL --retry 3 -o "$tmp/melonds.tar.gz" \
        "https://codeload.github.com/melonDS-emu/melonDS/tar.gz/refs/tags/$MELONDS_TAG"
    mkdir -p "$ROOT/Vendor/melonDS"
    top="melonDS-$MELONDS_TAG"
    tar -xzf "$tmp/melonds.tar.gz" -C "$ROOT/Vendor/melonDS" --strip-components 1 \
        --exclude "$top/src/frontend" --exclude "$top/src/ARMJIT*.cpp" --exclude "$top/src/ARMJIT_A64" --exclude "$top/src/ARMJIT_x64" --exclude "$top/src/dolphin" \
        --exclude "$top/src/debug" --exclude "$top/src/*OpenGL*" --exclude "$top/src/GPU3D_Compute*" \
        --exclude "$top/src/net/pcap" --exclude "$top/src/teakra/externals" \
        "$top/LICENSE" "$top/README.md" "$top/src"
    echo "$MELONDS_TAG" > "$ROOT/Vendor/melonDS/VERSION"
    rm -rf "$tmp"
fi

# Azahar (GPL-3.0-or-later), the 3DS core: its release's full source, with the
# libraries it builds in (each under its own licence). scripts/build-azahar.sh
# patches it (scripts/patches) and builds it without its JIT. MoltenVK is
# downloaded by Azahar's own build from KhronosGroup's release.
if [ ! -f "$ROOT/Vendor/azahar/src/core/core.cpp" ]; then
    echo "==> Fetching Azahar $AZAHAR_TAG"
    tmp="$(mktemp -d)"
    file="azahar-unified-source-$AZAHAR_TAG.tar.xz"
    curl -fL --retry 3 -o "$tmp/$file" \
        "https://github.com/azahar-emu/azahar/releases/download/$AZAHAR_TAG/$file"
    echo "$AZAHAR_SHA256  $tmp/$file" | shasum -a 256 -c - >/dev/null \
        || { echo "Azahar download doesn't match its checksum" >&2; exit 1; }
    mkdir -p "$ROOT/Vendor/azahar"
    tar -xJf "$tmp/$file" -C "$ROOT/Vendor/azahar" --strip-components 1
    rm -rf "$tmp"
fi

echo "Setup done. Next: ./scripts/build-mgba.sh, ./scripts/build-sameboy.sh, ./scripts/build-bsnes.sh, ./scripts/build-melonds.sh and ./scripts/build-azahar.sh"
