// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// The SNES core: bsnes (GPL-3.0-or-later) behind a small C API, built by
// scripts/build-bsnes.sh into Vendor/bsnes.xcframework. Only these functions
// are visible outside the library; everything of bsnes's is kept inside it.
// bsnes keeps the console in global state, so one game runs at a time.

#ifndef EMUCORE_SNES_H
#define EMUCORE_SNES_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct SNESCore SNESCore;

/// Buttons, in EmuCore's key bits (EmuKeyA ... EmuKeyY).
enum {
    SNESKeyA = 1 << 0, SNESKeyB = 1 << 1, SNESKeySelect = 1 << 2, SNESKeyStart = 1 << 3,
    SNESKeyRight = 1 << 4, SNESKeyLeft = 1 << 5, SNESKeyUp = 1 << 6, SNESKeyDown = 1 << 7,
    SNESKeyR = 1 << 8, SNESKeyL = 1 << 9, SNESKeyX = 1 << 10, SNESKeyY = 1 << 11,
};

const char *snes_version(void);

/// Loads a game (.sfc/.smc, with or without a copier header) and its battery
/// save (`save_path`, created when the game first saves).
SNESCore *snes_create(const char *rom_path, const char *save_path, unsigned sample_rate,
                      char *error, size_t error_len);
void snes_destroy(SNESCore *core);

void snes_game_title(const SNESCore *core, char *out, size_t out_len);
/// 256x224 (or 256x239 for overscan games), R,G,B,X bytes per pixel.
void snes_video_size(const SNESCore *core, unsigned *width, unsigned *height);
const uint32_t *snes_framebuffer(const SNESCore *core);
size_t snes_video_stride(const SNESCore *core);
double snes_frames_per_second(const SNESCore *core);

void snes_set_keys(SNESCore *core, uint32_t keys);
void snes_run_frame(SNESCore *core);
void snes_reset(SNESCore *core);
void snes_set_speed(SNESCore *core, unsigned multiplier);
size_t snes_read_audio(SNESCore *core, int16_t *out, size_t max_frames);

bool snes_flush_save(SNESCore *core);
bool snes_save_state(SNESCore *core, const char *path);
bool snes_load_state(SNESCore *core, const char *path);
uint8_t *snes_save_state_to_memory(SNESCore *core, size_t *size);
bool snes_load_state_from_memory(SNESCore *core, const uint8_t *data, size_t size);
/// Cheats as "address=value" or "address=compare?value" (hex), several joined by "+" or a line each.
void snes_set_cheats(SNESCore *core, const char *const *cheats, size_t count, bool *accepted);

#ifdef __cplusplus
}
#endif

#endif
