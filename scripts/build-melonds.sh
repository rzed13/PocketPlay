#!/bin/bash
# PocketPlay
# Copyright (C) 2026 rzed13
# SPDX-License-Identifier: GPL-3.0-or-later
#
# Builds the DS core: melonDS's emulator (GPL-3.0-or-later), the libraries it
# bundles, and PocketPlay's frontend for it (EmuCore/nds) as one static library
# for iOS devices and the simulator, packaged as Vendor/melonDS.xcframework.
#
# Interpreter and software renderer only: the JIT recompilers and OpenGL
# renderers are never fetched or built. Each slice is linked into one object
# first, keeping only the nds_* API visible.
# Run ./scripts/setup.sh first.
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/melonDS/src"
BUILD="$ROOT/Vendor/build/melonDS"
OUT="$ROOT/Vendor/melonDS.xcframework"
FRONTEND="$ROOT/EmuCore/nds"
MIN_IOS="16.0"

if [ ! -f "$SRC/NDS.cpp" ]; then
    echo "melonDS source missing. Run ./scripts/setup.sh first." >&2
    exit 1
fi
VERSION="$(cat "$ROOT/Vendor/melonDS/VERSION")"

rm -rf "$BUILD" "$OUT"
mkdir -p "$BUILD/gen"
cat > "$BUILD/gen/version.h" <<H
#ifndef VERSION_H
#define VERSION_H
#define MELONDS_URL            "https://melonds.kuribo64.net"
#define MELONDS_VERSION_BASE   "$VERSION"
#define MELONDS_VERSION_SUFFIX ""
#define MELONDS_VERSION        MELONDS_VERSION_BASE MELONDS_VERSION_SUFFIX
#endif
H
cat > "$BUILD/gen/libslirp-version.h" <<H
#ifndef LIBSLIRP_VERSION_H_
#define LIBSLIRP_VERSION_H_
#define SLIRP_MAJOR_VERSION 4
#define SLIRP_MINOR_VERSION 8
#define SLIRP_MICRO_VERSION 0
#define SLIRP_VERSION_STRING "4.8.0"
#define SLIRP_CHECK_VERSION(major,minor,micro) (SLIRP_MAJOR_VERSION > (major) || \
    (SLIRP_MAJOR_VERSION == (major) && SLIRP_MINOR_VERSION > (minor)) || \
    (SLIRP_MAJOR_VERSION == (major) && SLIRP_MINOR_VERSION == (minor) && SLIRP_MICRO_VERSION >= (micro)))
#endif
H

# The core's own list (src/CMakeLists.txt), less the JIT and OpenGL parts.
CXX_SOURCES=()
for f in ARCodeFile ARDatabaseDAT AREngine ARM ARMInterpreter ARMInterpreter_ALU ARMInterpreter_Branch \
         ARMInterpreter_LoadStore CP15 CRC32 DMA DMA_Timings DSi DSi_AES DSi_Camera DSi_DSP DSi_I2C DSi_I2S \
         DSi_NAND DSi_NDMA DSi_NWifi DSi_SD DSi_SPI_TSC FATIO FATStorage GBACart GBACartMotionPak GPU \
         GPU2D GPU2D_Soft GPU3D GPU3D_Soft GPU3D_Texcache Mic NDS NDSCart NDSCartR4 ROMList FreeBIOS RTC \
         Savestate SPI SPI_Firmware SPU Utils Wifi WifiAP \
         DSP_HLE/UcodeBase DSP_HLE/AACUcode DSP_HLE/G711Ucode DSP_HLE/GraphicsUcode \
         net/Net net/Net_Slirp net/PacketDispatcher; do
    [ -f "$SRC/$f.cpp" ] || { echo "missing $SRC/$f.cpp (melonDS layout changed?)" >&2; exit 1; }
    CXX_SOURCES+=("$SRC/$f.cpp")
done
for f in ahbm apbp btdmp disassembler dma timer memory_interface mmio parser processor teakra; do
    CXX_SOURCES+=("$SRC/teakra/src/$f.cpp")
done
CXX_SOURCES+=("$FRONTEND/EmuCoreNDS.cpp")
C_SOURCES=("$SRC/fatfs/ff.c" "$SRC/fatfs/ffsystem.c" "$SRC/fatfs/ffunicode.c" "$SRC/sha1/sha1.c"
           "$SRC/tiny-AES-c/aes.c" "$SRC/xxhash/xxhash.c" "$SRC/blip-buf/blip_buf.c")
SLIRP_SOURCES=()
for f in arp_table bootp cksum dhcpv6 dnssearch if ip6_icmp ip6_input ip6_output ip_icmp ip_input ip_output \
         mbuf misc ncsi ndp_table sbuf slirp socket state stream tcp_input tcp_output tcp_subr tcp_timer \
         tftp udp6 udp util version vmstate; do
    SLIRP_SOURCES+=("$SRC/net/libslirp/src/$f.c")
done
SLIRP_SOURCES+=("$SRC/net/libslirp/glib/glib.c")

grep -o 'nds_[a-z_]*(' "$FRONTEND/EmuCoreNDS.h" | tr -d '(' | sort -u | sed 's/^/_/' > "$BUILD/exports.txt"

build_slice() { # name sdk "archs" target-suffix
    local name="$1" sdk="$2" archs="$3" suffix="$4"
    local sysroot; sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local thins=()
    for arch in $archs; do
        local obj="$BUILD/$name/$arch"
        mkdir -p "$obj"
        local target="$arch-apple-ios$MIN_IOS$suffix"
        echo "==> Compiling melonDS for $name ($arch)"
        local jobs=0
        for f in "${CXX_SOURCES[@]}"; do
            local o="$obj/$(echo "${f#$ROOT/}" | tr '/' '_').o"
            xcrun --sdk "$sdk" clang++ -c "$f" -o "$o" -target "$target" -isysroot "$sysroot" \
                -std=c++17 -O3 -fwrapv -DNDEBUG -DLIBSLIRP_STATIC_BUILD \
                -I"$SRC" -I"$SRC/net" -I"$SRC/teakra/include" -I"$SRC/net/libslirp/src" -I"$BUILD/gen" -w &
            jobs=$((jobs + 1)); if [ "$jobs" -ge 12 ]; then wait; jobs=0; fi
        done
        for f in "${C_SOURCES[@]}"; do
            local o="$obj/$(echo "${f#$ROOT/}" | tr '/' '_').o"
            xcrun --sdk "$sdk" clang -c "$f" -o "$o" -target "$target" -isysroot "$sysroot" \
                -std=gnu11 -O3 -DNDEBUG -I"$SRC" -w &
            jobs=$((jobs + 1)); if [ "$jobs" -ge 12 ]; then wait; jobs=0; fi
        done
        for f in "${SLIRP_SOURCES[@]}"; do
            local o="$obj/$(echo "${f#$ROOT/}" | tr '/' '_').o"
            xcrun --sdk "$sdk" clang -c "$f" -o "$o" -target "$target" -isysroot "$sysroot" \
                -std=gnu11 -O2 -fno-common -DNDEBUG -DLIBSLIRP_STATIC_BUILD -DBUILDING_LIBSLIRP -DG_LOG_DOMAIN='"Slirp"' \
                -I"$SRC/net/libslirp/glib" -I"$SRC/net/libslirp/src" -I"$BUILD/gen" -w &
            jobs=$((jobs + 1)); if [ "$jobs" -ge 12 ]; then wait; jobs=0; fi
        done
        wait
        local count; count=$(ls "$obj"/*.o | wc -l)
        local expected=$(( ${#CXX_SOURCES[@]} + ${#C_SOURCES[@]} + ${#SLIRP_SOURCES[@]} ))
        if [ "$count" -ne "$expected" ]; then echo "Only $count of $expected files compiled." >&2; exit 1; fi
        # One object with only the nds_* API left global.
        xcrun --sdk "$sdk" ld -r -arch "$arch" -exported_symbols_list "$BUILD/exports.txt" \
            "$obj"/*.o -o "$obj/melonds-core.o"
        xcrun libtool -static -o "$obj/libmelonds.a" "$obj/melonds-core.o"
        thins+=("$obj/libmelonds.a")
    done
    mkdir -p "$BUILD/$name/lib"
    lipo -create "${thins[@]}" -output "$BUILD/$name/lib/libmelonds.a"
}

build_slice ios iphoneos "arm64" ""
build_slice simulator iphonesimulator "arm64 x86_64" "-simulator"

HEADERS="$BUILD/include"
mkdir -p "$HEADERS/melonds"
cp "$FRONTEND/EmuCoreNDS.h" "$HEADERS/melonds/"

echo "==> Creating $OUT"
xcodebuild -create-xcframework \
    -library "$BUILD/ios/lib/libmelonds.a" -headers "$HEADERS" \
    -library "$BUILD/simulator/lib/libmelonds.a" -headers "$HEADERS" \
    -output "$OUT"
# Notices for the libraries built in with melonDS, shown under Settings › Credits.
NOTICES="$ROOT/PocketPlay/Resources/melonDS-NOTICES.txt"
{
    echo "melonDS $VERSION - Copyright 2016-2025 melonDS team."
    echo "GNU General Public License v3 or later (full text: GPL-3.0)."
    echo "Built unmodified by PocketPlay: interpreter and software renderer only."
    section() { echo; echo "------------------------------------------------------------------------"; echo "$1"; echo "------------------------------------------------------------------------"; }
    section "FreeBIOS (melonDS's own BIOS replacement), BSD 2-Clause"
    sed -n '1,25p' "$SRC/FreeBIOS.h"
    section "Teakra, MIT License"
    cat "$SRC/teakra/LICENSE"
    section "libslirp, BSD 3-Clause and MIT licences"
    cat "$SRC/net/libslirp/COPYRIGHT"
    section "FatFs, by ChaN"
    cat "$SRC/fatfs/LICENSE.txt"
    section "xxHash, BSD 2-Clause"
    sed -n '1,34p' "$SRC/xxhash/xxhash.h"
    section "SHA-1, by Steve Reid: public domain"
    section "tiny-AES-c: The Unlicense (public domain)"
    cat "$SRC/tiny-AES-c/unlicense.txt"
    section "blip_buf, by Shay Green: GNU Lesser General Public License v2.1 or later"
    cat "$SRC/blip-buf/license.txt"
} > "$NOTICES"

echo "Done. Now run: xcodegen generate"
