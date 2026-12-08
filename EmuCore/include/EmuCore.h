// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

// EmuCore: a small C API over the emulation cores that the Swift app talks
// to: mGBA (MPL 2.0) for every system, and optionally SameBoy (Expat) for
// Game Boy and Game Boy Color. Swift never touches either core's structs.

#ifndef EMUCORE_H
#define EMUCORE_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct EmuCore EmuCore;

typedef enum {
    EmuPlatformUnknown = 0,
    EmuPlatformGB = 1,   // Game Boy and Game Boy Color
    EmuPlatformGBA = 2,
} EmuPlatform;

// Button bitmask. Matches mGBA's key order, which GB and GBA cores share.
typedef enum {
    EmuKeyA      = 1 << 0,
    EmuKeyB      = 1 << 1,
    EmuKeySelect = 1 << 2,
    EmuKeyStart  = 1 << 3,
    EmuKeyRight  = 1 << 4,
    EmuKeyLeft   = 1 << 5,
    EmuKeyUp     = 1 << 6,
    EmuKeyDown   = 1 << 7,
    EmuKeyR      = 1 << 8,
    EmuKeyL      = 1 << 9,
} EmuKey;

/// Which emulation core runs a game.
typedef enum {
    EmuCoreMGBA = 0,
    EmuCoreSameBoy = 1,   // Game Boy and Game Boy Color only
} EmuCoreKind;

/// The core's display name and version, e.g. "mGBA" and "0.10.5".
/// Save states record these so a state is only loaded by the core that made it.
const char *emu_core_name(EmuCoreKind kind);
const char *emu_core_version(EmuCoreKind kind);

/// Detects the platform of a ROM file without starting a core.
EmuPlatform emu_detect_platform(const char *rom_path);

/// Loads a ROM and its battery save. `save_path` is created if missing.
/// Returns NULL on failure and writes a message into `error` if given.
EmuCore *emu_create(const char *rom_path, const char *save_path,
                    unsigned audio_sample_rate,
                    char *error, size_t error_len);
/// Like emu_create, with a choice of core. SameBoy is only used for Game Boy
/// and Game Boy Color games (it falls back to mGBA for anything else) and
/// reads its boot ROMs (dmg_boot.bin, cgb_boot.bin, ...) from `boot_rom_dir`.
EmuCore *emu_create_with_core(EmuCoreKind kind,
                              const char *rom_path, const char *save_path,
                              const char *boot_rom_dir,
                              unsigned audio_sample_rate,
                              char *error, size_t error_len);
void emu_destroy(EmuCore *core);

/// The core actually running this game.
EmuCoreKind emu_core_kind(const EmuCore *core);

EmuPlatform emu_platform(const EmuCore *core);
void emu_game_title(const EmuCore *core, char *out, size_t out_len);

/// Visible screen size: 160x144 for GB/GBC, 240x160 for GBA.
void emu_video_size(const EmuCore *core, unsigned *width, unsigned *height);
/// Pixels are 32-bit, laid out as R,G,B,X bytes in memory.
/// Row stride is `emu_video_stride` pixels.
const uint32_t *emu_framebuffer(const EmuCore *core);
size_t emu_video_stride(const EmuCore *core);

/// Native frame rate (about 59.73 fps for all three systems).
double emu_frames_per_second(const EmuCore *core);

void emu_set_keys(EmuCore *core, uint32_t keys);
void emu_run_frame(EmuCore *core);
void emu_reset(EmuCore *core);
/// Fast forward: 1 = normal speed. Keeps audio continuous at N times speed.
void emu_set_speed(EmuCore *core, unsigned multiplier);

/// Reads interleaved stereo int16 samples produced so far.
/// Returns the number of stereo frames written (each frame is 2 samples).
size_t emu_read_audio(EmuCore *core, int16_t *out, size_t max_frames);

/// Writes the battery save to disk now instead of waiting for mGBA's own
/// delayed write. Call on the emulation thread. False if the game has none.
bool emu_flush_save(EmuCore *core);

/// Colours for original Game Boy games (not Game Boy Color games, which bring
/// their own): four 0xRRGGBB values from lightest to darkest, or NULL for the
/// core's own grey. Takes effect on the next frame, in both cores.
void emu_set_dmg_palette(EmuCore *core, const uint32_t *colors);

/// Games made for the Super Game Boy normally run as one in mGBA, which colours
/// them itself. When true, cores created afterwards run them as an original
/// Game Boy instead, so `emu_set_dmg_palette` colours them too. (SameBoy always
/// runs them as an original Game Boy.)
void emu_set_sgb_games_as_dmg(bool enabled);

/// Save states, stored as files the app manages.
bool emu_save_state(EmuCore *core, const char *path);
bool emu_load_state(EmuCore *core, const char *path);

#ifdef __cplusplus
}
#endif

#endif
