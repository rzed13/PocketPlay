#!/bin/bash
# Builds SameBoy's emulation core (Core/ only, Expat licence) as a static
# library for iOS devices and the simulator, packaged as
# Vendor/SameBoy.xcframework, and assembles SameBoy's own open-source boot
# ROMs (BootROMs/, Expat licence) into PocketPlay/Resources/BootROMs.
#
# Nothing from SameBoy's iOS/, Cocoa/, HexFiend/ or other frontends is used.
# Run ./scripts/setup.sh first. Needs Xcode and rgbds (brew install rgbds).
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
SRC="$ROOT/Vendor/SameBoy"
BUILD="$ROOT/Vendor/build/sameboy"
OUT="$ROOT/Vendor/SameBoy.xcframework"
ROMS_OUT="$ROOT/PocketPlay/Resources/BootROMs"
MIN_IOS="16.0"

if [ ! -f "$SRC/Core/gb.c" ]; then
    echo "SameBoy source missing. Run ./scripts/setup.sh first." >&2
    exit 1
fi
for tool in rgbasm rgblink rgbgfx; do
    if ! command -v "$tool" >/dev/null; then
        echo "Missing $tool. Install it with: brew install rgbds" >&2
        exit 1
    fi
done

VERSION="$(sed -n 's/^VERSION := //p' "$SRC/version.mk")"
YEAR="$(grep -oE '20[2-9][0-9]' "$SRC/LICENSE" | head -1)"

# Features the app does not use are compiled out. EmuCoreSameBoy.c defines
# the same macros before including the headers, because they change the
# size of SameBoy's state struct. Keep the two lists identical.
FEATURE_FLAGS=(-DGB_DISABLE_DEBUGGER -DGB_DISABLE_CHEATS -DGB_DISABLE_CHEAT_SEARCH -DGB_DISABLE_REWIND)
SKIP="debugger.c sm83_disassembler.c symbol_hash.c cheats.c cheat_search.c rewind.c"

SOURCES=()
for f in "$SRC"/Core/*.c; do
    case " $SKIP " in *" $(basename "$f") "*) continue ;; esac
    SOURCES+=("$f")
done

build_slice() { # name sdk "archs" target-suffix
    local name="$1" sdk="$2" archs="$3" suffix="$4"
    local sysroot; sysroot="$(xcrun --sdk "$sdk" --show-sdk-path)"
    local thins=()
    for arch in $archs; do
        local obj="$BUILD/$name/$arch"
        mkdir -p "$obj"
        echo "==> Compiling SameBoy Core for $name ($arch)"
        for f in "${SOURCES[@]}"; do
            xcrun --sdk "$sdk" clang -c "$f" -o "$obj/$(basename "$f" .c).o" \
                -target "$arch-apple-ios$MIN_IOS$suffix" -isysroot "$sysroot" \
                -std=gnu11 -O3 -fno-common -D_GNU_SOURCE -D_USE_MATH_DEFINES \
                -DGB_INTERNAL "${FEATURE_FLAGS[@]}" \
                -DGB_VERSION="\"$VERSION\"" -DGB_COPYRIGHT_YEAR="\"$YEAR\"" \
                -I"$SRC" -w
        done
        xcrun libtool -static -o "$obj/libsameboy.a" "$obj"/*.o
        thins+=("$obj/libsameboy.a")
    done
    mkdir -p "$BUILD/$name/lib"
    lipo -create "${thins[@]}" -output "$BUILD/$name/lib/libsameboy.a"
}

rm -rf "$BUILD" "$OUT"
build_slice ios iphoneos "arm64" ""
build_slice simulator iphonesimulator "arm64 x86_64" "-simulator"

# Public headers go under sameboy/ so they cannot clash with mGBA's.
HEADERS="$BUILD/include"
mkdir -p "$HEADERS/sameboy"
cp "$SRC"/Core/*.h "$HEADERS/sameboy/"

echo "==> Creating $OUT"
xcodebuild -create-xcframework \
    -library "$BUILD/ios/lib/libsameboy.a" -headers "$HEADERS" \
    -library "$BUILD/simulator/lib/libsameboy.a" -headers "$HEADERS" \
    -output "$OUT"

# Boot ROMs: SameBoy's own replacements, written from scratch and free to
# redistribute. They are not Nintendo's boot ROMs.
echo "==> Assembling SameBoy boot ROMs"
RB="$BUILD/bootroms"
mkdir -p "$RB" "$ROMS_OUT"
cc -std=c99 -Wall -O2 "$SRC/BootROMs/pb12.c" -o "$RB/pb12"
rgbgfx -Z -u -c embedded -o "$RB/SameBoyLogo.2bpp" "$SRC/BootROMs/SameBoyLogo.png"
"$RB/pb12" < "$RB/SameBoyLogo.2bpp" > "$RB/SameBoyLogo.pb12"
for rom in dmg_boot cgb_boot agb_boot mgb_boot sgb_boot sgb2_boot cgb0_boot; do
    asm="$SRC/BootROMs/$rom.asm"
    rgbasm --include "$RB/" --include "$SRC/BootROMs/" -o "$RB/$rom.o" "$asm"
    rgblink -x -o "$ROMS_OUT/$rom.bin" "$RB/$rom.o"
done
ls -l "$ROMS_OUT"

echo "Done. Now run: xcodegen generate"
