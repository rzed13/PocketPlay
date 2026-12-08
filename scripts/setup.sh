#!/bin/bash
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# One-time setup: fetches the pinned mGBA, SameBoy and bsnes sources and
# checks for build tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MGBA_TAG="0.10.5"   # Keep in sync with CreditsView.swift
SAMEBOY_TAG="v1.0.5"
# bsnes has no recent release tags; this is master on 2026-12-02.
BSNES_COMMIT="4412031b8afb4f6b5d983ba1b72822dd9cdd3962"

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

echo "Setup done. Next: ./scripts/build-mgba.sh, ./scripts/build-sameboy.sh and ./scripts/build-bsnes.sh"
