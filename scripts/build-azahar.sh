#!/bin/zsh
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the 3DS core (Azahar, GPL-3.0-or-later) and EmuCore/n3ds into
# Vendor/Azahar.xcframework, for iPhone and the iPhone simulator.
#
# - The CPU runs on FastInterp, Azahar's interpreter: dynarmic and the shader
#   JIT are left out of the build (CITRA_NO_JIT), since iOS allows no JIT.
# - Graphics use Vulkan through MoltenVK (Apache-2.0), which Azahar's build
#   downloads from KhronosGroup's own release.
# - The built-in console keys are left out (ENABLE_BUILTIN_KEYBLOB=OFF).
#
# Needs: Xcode, CMake, and the source from scripts/setup.sh in Vendor/azahar.
set -euo pipefail
ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/azahar"
PATCH="$ROOT/scripts/patches/azahar-2127.1.patch"
FRONTEND="$ROOT/EmuCore/n3ds"
BUILD="$ROOT/Vendor/build"
OUT="$ROOT/Vendor/Azahar.xcframework"
MIN_IOS=17.0

[ -f "$SRC/src/core/core.cpp" ] || { echo "Vendor/azahar is missing: run scripts/setup.sh" >&2; exit 1; }

# The PocketPlay changes, once.
if ! grep -q "present_to_window" "$SRC/src/video_core/renderer_vulkan/renderer_vulkan.h"; then
    echo "==> Patching Azahar"
    patch -p1 -d "$SRC" --forward < "$PATCH"
fi
# The screenshot that hands PocketPlay each frame leaked the frame's image (several MB a
# frame) until iOS closed the app for its memory; free it.
if ! grep -q "PocketPlay: free the frame's image" "$SRC/src/video_core/renderer_vulkan/renderer_vulkan.cpp"; then
    echo "==> Patching Azahar: screenshot leak"
    patch -p1 -d "$SRC" --forward < "$ROOT/scripts/patches/azahar-screenshot-leak.patch"
fi

# A state kept the full path of each save folder, and iOS moves an app's folder when it's
# reinstalled: a game started from such a state saved into a folder that no longer existed
# and hung (Super Mario 3D Land). Paths in states are now relative to the user folder, and
# old states' paths are moved to the current folder.
if ! grep -q "RebaseAppContainerPath" "$SRC/src/common/file_util.h"; then
    echo "==> Patching Azahar: paths in states"
    patch -p1 -d "$SRC" --forward < "$ROOT/scripts/patches/azahar-state-paths.patch"
fi

grep -o 'n3ds_[a-z_0-9]*(' "$FRONTEND/EmuCore3DS.h" | tr -d '(' | sort -u | sed 's/^/_/' > "$BUILD/azahar-exports.txt"

build_slice() { # name sdk
    local name="$1" sdk="$2"
    local dir="$BUILD/azahar-$name"
    echo "==> Building Azahar for $name"
    cmake -S "$SRC" -B "$dir" -G "Unix Makefiles" -DCMAKE_BUILD_TYPE=Release \
        -DCMAKE_SYSTEM_NAME=iOS -DCMAKE_OSX_SYSROOT="$sdk" -DCMAKE_OSX_ARCHITECTURES=arm64 \
        -DCMAKE_OSX_DEPLOYMENT_TARGET=$MIN_IOS -DCITRA_NO_JIT=ON -DCITRA_STATIC_MOLTENVK=ON \
        -DENABLE_QT=OFF -DENABLE_SDL2=OFF -DENABLE_VULKAN=ON -DENABLE_OPENGL=OFF \
        -DENABLE_SOFTWARE_RENDERER=OFF -DENABLE_BUILTIN_KEYBLOB=OFF -DENABLE_WEB_SERVICE=OFF \
        -DENABLE_SCRIPTING=OFF -DENABLE_OPENAL=OFF -DENABLE_CUBEB=OFF -DENABLE_LIBUSB=OFF \
        -DENABLE_TESTS=OFF -DENABLE_ROOM=OFF -DENABLE_GDBSTUB=OFF -DENABLE_LTO=OFF \
        -DCITRA_WARNINGS_AS_ERRORS=OFF -DCITRA_USE_PRECOMPILED_HEADERS=OFF > "$dir.config.log"
    make -C "$dir" -j"$(sysctl -n hw.ncpu)" citra_core video_core audio_core > "$dir.build.log" \
        || { grep -E "error:" "$dir.build.log" | head -20 >&2; exit 1; }

    local sysroot; sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local suffix=""; [ "$sdk" = iphonesimulator ] && suffix="-simulator"
    # The bridge is compiled with the same include paths and defines as Azahar's video_core.
    local flags="$dir/src/video_core/CMakeFiles/video_core.dir/flags.make"
    local includes=(${(z)"$(sed -n 's/^CXX_INCLUDES = //p' "$flags")"})
    local defines=(${(z)"$(sed -n 's/^CXX_DEFINES = //p' "$flags")"})
    xcrun --sdk "$sdk" clang++ -c "$FRONTEND/EmuCore3DS.mm" -o "$dir/EmuCore3DS.o" \
        -target "arm64-apple-ios$MIN_IOS$suffix" -isysroot "$sysroot" -std=c++20 -O2 -fobjc-arc \
        "${defines[@]}" "${includes[@]}" -w

    local moltenvk="$dir/externals/MoltenVK/MoltenVK/static/MoltenVK.xcframework"
    moltenvk="$moltenvk/$([ "$sdk" = iphonesimulator ] && echo ios-arm64_x86_64-simulator || echo ios-arm64)/libMoltenVK.a"
    local libs=("${(@f)$(find "$dir" -name '*.a' ! -name 'libMoltenVK.a' | sort)}")
    # One object holding the bridge and everything it uses from Azahar and
    # MoltenVK, with only the n3ds_* API left global.
    xcrun --sdk "$sdk" ld -r -arch arm64 -exported_symbols_list "$BUILD/azahar-exports.txt" \
        "$dir/EmuCore3DS.o" "${libs[@]}" "$moltenvk" -o "$dir/azahar-core.o"
    mkdir -p "$dir/lib"
    rm -f "$dir/lib/libazahar.a"
    xcrun libtool -static -o "$dir/lib/libazahar.a" "$dir/azahar-core.o"
}

build_slice ios iphoneos
build_slice simulator iphonesimulator

HEADERS="$BUILD/azahar-include"
rm -rf "$HEADERS"; mkdir -p "$HEADERS/azahar"
cp "$FRONTEND/EmuCore3DS.h" "$HEADERS/azahar/"
rm -rf "$OUT"
xcodebuild -create-xcframework \
    -library "$BUILD/azahar-ios/lib/libazahar.a" -headers "$HEADERS" \
    -library "$BUILD/azahar-simulator/lib/libazahar.a" -headers "$HEADERS" \
    -output "$OUT"
echo "==> $OUT"
