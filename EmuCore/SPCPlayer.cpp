// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later
//
// .spc playback on snes_spc (Shay Green's SNES SPC-700 and S-DSP emulator,
// LGPL-2.1-or-later, Vendor/snes_spc, unmodified). It makes 32 kHz stereo;
// this resamples it to the app's rate.

#include "MusicPlayer.h"

// Every device PocketPlay runs on is little-endian (the snes_spc sources get the same flag in project.yml).
#define BLARGG_LITTLE_ENDIAN 1

#include "Snes_Spc.h"
#include "Spc_Filter.h"

#include <new>
#include <stdlib.h>
#include <string.h>
#include <vector>

struct SPCPlayer {
    Snes_Spc spc;
    SPC_Filter filter;
    std::vector<uint8_t> file;
    unsigned rate;
    // Resampling: the two 32 kHz frames around the read position.
    short block[1024 * 2];
    int blockFrames = 0, blockPos = 0;
    double phase = 0;        // between frame 0 and 1 of prev/next
    short prev[2] = {0, 0}, next[2] = {0, 0};

    bool load() {
        if (spc.load_spc(file.data(), (long) file.size())) return false;
        spc.clear_echo();
        filter.clear();
        blockFrames = blockPos = 0;
        phase = 0;
        prev[0] = prev[1] = next[0] = next[1] = 0;
        return true;
    }

    void pull(short out[2]) {
        if (blockPos >= blockFrames) {
            spc.play(1024 * 2, block);
            filter.run(block, 1024 * 2);
            blockFrames = 1024;
            blockPos = 0;
        }
        out[0] = block[blockPos * 2];
        out[1] = block[blockPos * 2 + 1];
        blockPos++;
    }
};

extern "C" SPCPlayer *spc_open(const uint8_t *data, size_t size, unsigned sample_rate) {
    if (!data || size < Snes_Spc::spc_min_file_size) return nullptr;
    SPCPlayer *p = new (std::nothrow) SPCPlayer();
    if (!p) return nullptr;
    p->rate = sample_rate ? sample_rate : 48000;
    p->file.assign(data, data + size);
    if (p->spc.init() || !p->load()) {
        delete p;
        return nullptr;
    }
    return p;
}

extern "C" void spc_restart(SPCPlayer *p) {
    if (p) p->load();
}

extern "C" void spc_render(SPCPlayer *p, int16_t *out, size_t frames) {
    if (!p) { memset(out, 0, frames * 4); return; }
    const double step = (double) Snes_Spc::sample_rate / p->rate;
    for (size_t i = 0; i < frames; i++) {
        while (p->phase >= 1) {
            p->prev[0] = p->next[0];
            p->prev[1] = p->next[1];
            p->pull(p->next);
            p->phase -= 1;
        }
        for (int c = 0; c < 2; c++) {
            out[i * 2 + c] = (int16_t) (p->prev[c] + (p->next[c] - p->prev[c]) * p->phase);
        }
        p->phase += step;
    }
}

extern "C" void spc_close(SPCPlayer *p) { delete p; }
