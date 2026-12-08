#!/bin/bash
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds mGBA as a static library for iOS devices and the iOS Simulator,
# then packages both into Vendor/mGBA.xcframework for Xcode to link.
#
# Needs: Xcode command line tools, CMake (brew install cmake).
# Run from the repository root:  ./scripts/build-mgba.sh
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/mgba"
BUILD="$ROOT/Vendor/build"
OUT="$ROOT/Vendor/mGBA.xcframework"
IOS_MIN="16.0"

if [ ! -f "$SRC/CMakeLists.txt" ]; then
    echo "mGBA source missing. Run ./scripts/setup.sh first." >&2
    exit 1
fi

# Only the emulation library: no frontends, scripting, debuggers, or optional deps.
COMMON_FLAGS=(
    -DCMAKE_SYSTEM_NAME=iOS
    -DCMAKE_POLICY_VERSION_MINIMUM=3.5
    -DCMAKE_OSX_DEPLOYMENT_TARGET="$IOS_MIN"
    -DCMAKE_BUILD_TYPE=Release
    -DLIBMGBA_ONLY=ON
    -DBUILD_STATIC=ON
    -DBUILD_SHARED=OFF
    -DBUILD_QT=OFF
    -DBUILD_SDL=OFF
    -DBUILD_GL=OFF
    -DBUILD_GLES2=OFF
    -DBUILD_GLES3=OFF
    -DBUILD_LTO=OFF
    -DUSE_EPOXY=OFF
    -DDISABLE_DEPS=ON
    -DUSE_DEBUGGERS=OFF
    -DUSE_GDB_STUB=OFF
    -DUSE_EDITLINE=OFF
    -DENABLE_SCRIPTING=OFF
    -DUSE_LUA=OFF
    -DUSE_DISCORD_RPC=OFF
    -DUSE_FFMPEG=OFF
    -DUSE_SQLITE3=OFF
    -DUSE_ELF=OFF
    -DM_CORE_GB=ON
    -DM_CORE_GBA=ON
)

build_slice() {
    local name="$1" sysroot="$2" archs="$3"
    local dir="$BUILD/$name"
    echo "==> Building mGBA for $name"
    cmake -S "$SRC" -B "$dir" -G Xcode \
        "${COMMON_FLAGS[@]}" \
        -DCMAKE_OSX_SYSROOT="$sysroot" \
        -DCMAKE_OSX_ARCHITECTURES="$archs" \
        -DCMAKE_INSTALL_PREFIX="$dir/install"
    cmake --build "$dir" --config Release --target mgba -- -sdk "$sysroot" CODE_SIGNING_ALLOWED=NO
    cmake --install "$dir" --config Release --component mgba-dev
    mkdir -p "$dir/install/lib"
    # Copy the final (universal) library, not the per-arch intermediates under Objects-normal.
    cp "$dir/Release-$sysroot/libmgba.a" "$dir/install/lib/libmgba.a"
}

# mGBA ships blip_buf (LGPL 2.1) for audio. The app has its own replacement
# (EmuCore/BandlimitedSynth.c), so take blip_buf's object out of the library.
strip_blip_buf() {
    local lib="$1" work
    work="$(mktemp -d)"
    local archs
    archs="$(lipo -archs "$lib")"
    local thins=()
    for arch in $archs; do
        if [ "$(echo "$archs" | wc -w)" -gt 1 ]; then
            lipo "$lib" -thin "$arch" -output "$work/$arch.a"
        else
            cp "$lib" "$work/$arch.a"
        fi
        local members
        members="$(ar -t "$work/$arch.a" | grep -i '^blip_buf' || true)"
        if [ -n "$members" ]; then
            ar -d "$work/$arch.a" $members
            ranlib "$work/$arch.a"
        fi
        thins+=("$work/$arch.a")
    done
    if [ "${#thins[@]}" -gt 1 ]; then
        lipo -create "${thins[@]}" -output "$lib"
    else
        cp "${thins[0]}" "$lib"
    fi
    rm -rf "$work"
    # Fail loudly if any blip_buf code is still defined in the library.
    if nm -g "$lib" 2>/dev/null | grep -E ' T _blip_' >/dev/null; then
        echo "blip_buf is still in $lib" >&2
        exit 1
    fi
    echo "==> Removed blip_buf from $lib"
}

rm -rf "$BUILD" "$OUT"
build_slice ios iphoneos arm64
build_slice simulator iphonesimulator "arm64;x86_64"
strip_blip_buf "$BUILD/ios/install/lib/libmgba.a"
strip_blip_buf "$BUILD/simulator/install/lib/libmgba.a"

echo "==> Creating $OUT"
xcodebuild -create-xcframework \
    -library "$BUILD/ios/install/lib/libmgba.a" -headers "$BUILD/ios/install/include" \
    -library "$BUILD/simulator/install/lib/libmgba.a" -headers "$BUILD/simulator/install/include" \
    -output "$OUT"

echo "Done. Now run: xcodegen generate && open PocketPlay.xcodeproj"
