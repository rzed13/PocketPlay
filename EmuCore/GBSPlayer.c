// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

#include "MusicPlayer.h"

#include <sameboy/pocketplay_config.h>

#include <sameboy/gb.h>
#include <stdlib.h>
#include <string.h>

#define GBS_RING 16384   // stereo frames

struct GBSPlayer {
    GB_gameboy_t *gb;
    int16_t ring[GBS_RING * 2];
    uint32_t pixels[256 * 224];   // nothing is shown, but the Game Boy still draws its frames
    size_t read, count;
};

static uint32_t encode(GB_gameboy_t *gb, uint8_t r, uint8_t g, uint8_t b) {
    (void) gb;
    return (uint32_t) r | ((uint32_t) g << 8) | ((uint32_t) b << 16);
}

static void sample(GB_gameboy_t *gb, GB_sample_t *s) {
    GBSPlayer *p = GB_get_user_data(gb);
    if (p->count == GBS_RING) { p->read = (p->read + 1) % GBS_RING; p->count--; }
    size_t w = (p->read + p->count) % GBS_RING;
    p->ring[w * 2] = s->left;
    p->ring[w * 2 + 1] = s->right;
    p->count++;
}

GBSPlayer *gbs_open(const uint8_t *data, size_t size, unsigned sample_rate, GBSInfo *info) {
    GBSPlayer *p = calloc(1, sizeof(GBSPlayer));
    GB_gameboy_t *gb = GB_alloc();
    if (!p || !gb) { free(p); if (gb) GB_dealloc(gb); return NULL; }
    // A Game Boy Color: plays everything a GBS holds, double-speed ones too.
    GB_init(gb, GB_MODEL_CGB_E);
    GB_set_user_data(gb, p);
    GB_set_rgb_encode_callback(gb, encode);
    GB_set_pixels_output(gb, p->pixels);
    GB_set_sample_rate(gb, sample_rate ? sample_rate : 48000);
    GB_apu_set_sample_callback(gb, sample);
    GB_set_highpass_filter_mode(gb, GB_HIGHPASS_ACCURATE);
    GB_gbs_info_t gi;
    if (GB_load_gbs_from_buffer(gb, data, size, &gi) != 0) {
        GB_free(gb); GB_dealloc(gb); free(p);
        return NULL;
    }
    p->gb = gb;
    if (info) {
        memset(info, 0, sizeof(*info));
        info->track_count = gi.track_count;
        info->first_track = gi.first_track;
        memcpy(info->title, gi.title, sizeof(info->title) - 1);
        memcpy(info->author, gi.author, sizeof(info->author) - 1);
        memcpy(info->copyright, gi.copyright, sizeof(info->copyright) - 1);
    }
    return p;
}

void gbs_start_track(GBSPlayer *p, unsigned track) {
    if (!p) return;
    GB_gbs_switch_track(p->gb, (uint8_t) track);
    p->read = p->count = 0;
}

static void render_some(GBSPlayer *p, int16_t *out, size_t frames);

void gbs_render(GBSPlayer *p, int16_t *out, size_t frames) {
    if (!p) { memset(out, 0, frames * 4); return; }
    // In pieces the ring can hold.
    while (frames > 0) {
        size_t n = frames < 4096 ? frames : 4096;
        render_some(p, out, n);
        out += n * 2;
        frames -= n;
    }
}

static void render_some(GBSPlayer *p, int16_t *out, size_t frames) {
    // GB_run is one instruction or one halted stretch. A track that stops making
    // sound mustn't hang here: give up after two seconds of Game Boy time
    // without a new sample (GB_run counts in 8 MHz units).
    uint64_t quiet = 0;
    size_t seen = p->count;
    while (p->count < frames && quiet < 16777216) {
        quiet += GB_run(p->gb);
        if (p->count != seen) { seen = p->count; quiet = 0; }
    }
    size_t n = p->count < frames ? p->count : frames;
    for (size_t i = 0; i < n; i++) {
        out[i * 2] = p->ring[p->read * 2];
        out[i * 2 + 1] = p->ring[p->read * 2 + 1];
        p->read = (p->read + 1) % GBS_RING;
    }
    p->count -= n;
    if (n < frames) memset(out + n * 2, 0, (frames - n) * 4);
}

void gbs_close(GBSPlayer *p) {
    if (!p) return;
    GB_free(p->gb);
    GB_dealloc(p->gb);
    free(p);
}
