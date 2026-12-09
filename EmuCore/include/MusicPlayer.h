// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#ifndef MUSIC_PLAYER_H
#define MUSIC_PLAYER_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

/// A Game Boy sound file (.gbs) played on SameBoy: the game's own music code
/// on an emulated Game Boy, with nothing but its sound chip heard.
typedef struct GBSPlayer GBSPlayer;

typedef struct {
    unsigned track_count;
    unsigned first_track;   // counted from 0
    char title[33];
    char author[33];
    char copyright[33];
} GBSInfo;

GBSPlayer *gbs_open(const uint8_t *data, size_t size, unsigned sample_rate, GBSInfo *info);
/// Starts `track` (counted from 0) from its beginning.
void gbs_start_track(GBSPlayer *player, unsigned track);
/// Fills `out` with `frames` stereo frames (left, right) of the playing track.
void gbs_render(GBSPlayer *player, int16_t *out, size_t frames);
void gbs_close(GBSPlayer *player);

/// A SNES sound file (.spc) played on snes_spc: the sound chip's memory and
/// registers as the game left them, run on from there.
typedef struct SPCPlayer SPCPlayer;

SPCPlayer *spc_open(const uint8_t *data, size_t size, unsigned sample_rate);
/// Back to the file's starting point.
void spc_restart(SPCPlayer *player);
void spc_render(SPCPlayer *player, int16_t *out, size_t frames);
void spc_close(SPCPlayer *player);

#ifdef __cplusplus
}
#endif

#endif
