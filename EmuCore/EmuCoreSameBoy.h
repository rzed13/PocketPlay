// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// Internal: the SameBoy backend behind the EmuCore API. EmuCore.c forwards
// every call here when a game was started with EmuCoreSameBoy.

#ifndef EMUCORE_SAMEBOY_H
#define EMUCORE_SAMEBOY_H

#include "EmuCore.h"

typedef struct SBCore SBCore;

SBCore *sb_create(const char *rom_path, const char *save_path, const char *boot_rom_dir,
                  unsigned audio_sample_rate, char *error, size_t error_len);
void sb_destroy(SBCore *sb);
void sb_game_title(const SBCore *sb, char *out, size_t out_len);
void sb_video_size(const SBCore *sb, unsigned *width, unsigned *height);
const uint32_t *sb_framebuffer(const SBCore *sb);
size_t sb_video_stride(const SBCore *sb);
double sb_frames_per_second(const SBCore *sb);
void sb_set_keys(SBCore *sb, uint32_t keys);
void sb_run_frame(SBCore *sb);
void sb_reset(SBCore *sb);
void sb_set_speed(SBCore *sb, unsigned multiplier);
size_t sb_read_audio(SBCore *sb, int16_t *out, size_t max_frames);
bool sb_flush_save(SBCore *sb);
bool sb_save_state(SBCore *sb, const char *path);
bool sb_load_state(SBCore *sb, const char *path);
uint8_t *sb_save_state_to_memory(SBCore *sb, size_t *size);
bool sb_load_state_from_memory(SBCore *sb, const uint8_t *data, size_t size);
void sb_set_cheats(SBCore *sb, const char *const *cheats, size_t count, bool *accepted);
const char *sb_version(void);
/// EmuSensor bits for the cartridge: MBC7 tilt, MBC5 rumble.
uint32_t sb_sensors(const SBCore *sb);
/// Gravity across the screen in g (right and up positive).
void sb_set_motion(SBCore *sb, float x, float y);
/// The rumble motor's strongest level since the last call, 0 to 1.
float sb_take_rumble(SBCore *sb);

#endif
