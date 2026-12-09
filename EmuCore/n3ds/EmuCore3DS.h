// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// The 3DS core: Azahar (GPL-3.0-or-later) behind a small C API, built by
// scripts/build-azahar.sh into Vendor/Azahar.xcframework. Azahar runs its
// ARM11 CPU with FastInterp, an interpreter (no JIT), and draws with Vulkan
// through MoltenVK; each finished frame is read back into an ordinary
// framebuffer. No console keys, system files or firmware are bundled, so only
// games that aren't encrypted can be loaded.

#ifndef EMUCORE_3DS_H
#define EMUCORE_3DS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct N3DSCore N3DSCore;

/// Buttons, in EmuCore's key bits (EmuKeyA ... EmuKeyY).
enum {
    N3DSKeyA = 1 << 0, N3DSKeyB = 1 << 1, N3DSKeySelect = 1 << 2, N3DSKeyStart = 1 << 3,
    N3DSKeyRight = 1 << 4, N3DSKeyLeft = 1 << 5, N3DSKeyUp = 1 << 6, N3DSKeyDown = 1 << 7,
    N3DSKeyR = 1 << 8, N3DSKeyL = 1 << 9, N3DSKeyX = 1 << 10, N3DSKeyY = 1 << 11,
};

/// The frame is 400x480: the top screen (400x240) above the bottom one
/// (320x240, centred, with black on both sides).
enum {
    N3DSFrameWidth = 400, N3DSFrameHeight = 480,
    N3DSTopWidth = 400, N3DSBottomWidth = 320, N3DSScreenHeight = 240,
};

const char *n3ds_version(void);

/// True if `path` looks like a 3DS program this core can try (by its contents).
bool n3ds_is_game(const char *path);

/// Loads a game. `user_dir` holds the emulated SD card and system data shared
/// by all games. `save_path` is this game's save, kept as one file: it's
/// unpacked into `user_dir` before the game starts, and written again by
/// `n3ds_flush_save`. Only one 3DS game can run at a time.
N3DSCore *n3ds_create(const char *rom_path, const char *save_path, const char *user_dir,
                      unsigned sample_rate, char *error, size_t error_len);
void n3ds_destroy(N3DSCore *core);
/// Drawing resolution, 1-3 times the console's, for games created after this call.
void n3ds_set_resolution(unsigned factor);
/// The frame's size in pixels: 400x480 times the resolution the game was opened with.
void n3ds_video_size(const N3DSCore *core, unsigned *width, unsigned *height);

void n3ds_game_title(const N3DSCore *core, char *out, size_t out_len);
/// 400x480, R,G,B,X bytes per pixel.
const uint32_t *n3ds_framebuffer(const N3DSCore *core);
double n3ds_frames_per_second(const N3DSCore *core);

void n3ds_set_keys(N3DSCore *core, uint32_t keys);
/// The circle pad, -1...1 on each axis (up is positive y).
void n3ds_set_circle_pad(N3DSCore *core, float x, float y);
/// A touch on the bottom screen, in its own pixels (0-319, 0-239).
void n3ds_touch(N3DSCore *core, int x, int y);
void n3ds_release_touch(N3DSCore *core);

void n3ds_run_frame(N3DSCore *core);
void n3ds_reset(N3DSCore *core);
void n3ds_set_speed(N3DSCore *core, unsigned multiplier);
size_t n3ds_read_audio(N3DSCore *core, int16_t *out, size_t max_frames);

bool n3ds_flush_save(N3DSCore *core);
bool n3ds_save_state(N3DSCore *core, const char *path);
bool n3ds_load_state(N3DSCore *core, const char *path);
/// Runs a save through a game's file steps and PocketPlay's packing, in `user_dir`; a line
/// per step goes to `report`. For tests. Not while a game runs.
bool n3ds_self_test_saves(const char *user_dir, char *report, size_t report_len);

#ifdef __cplusplus
}
#endif

#endif
