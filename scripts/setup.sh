#!/bin/bash
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-2.0-or-later
#
# One-time setup: fetches the pinned mGBA and SameBoy sources and checks for
# build tools.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
MGBA_TAG="0.10.5"   # Keep in sync with CreditsView.swift
SAMEBOY_TAG="v1.0.5"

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

echo "Setup done. Next: ./scripts/build-mgba.sh and ./scripts/build-sameboy.sh"
