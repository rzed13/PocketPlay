// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// BandlimitedSynth: PocketPlay's own band-limited audio resampler.
//
// mGBA's sound chips describe their output as "the wave changed by D at
// clock T". This file turns those steps into 16-bit samples at the output
// rate. It provides the small blip_* C interface that mGBA's audio code
// calls, so it replaces the LGPL-licensed blip_buf that mGBA ships with.
// scripts/build-mgba.sh removes blip_buf's object file from libmgba.a, and
// the app links this file instead.
//
// How it works: each step is spread over KERNEL_TAPS output samples using a
// windowed-sinc impulse (sampled at one of PHASES sub-sample offsets), added
// into a difference buffer. Reading integrates that buffer back into a wave,
// with a gentle high-pass filter to remove DC offset.
//
// Written for PocketPlay. Not derived from blip_buf.

#include <math.h>
#include <stdint.h>
#include <stdlib.h>
#include <string.h>

// --- Interface expected by mGBA (declared here so we don't depend on its header) ---

typedef struct blip_t blip_t;

blip_t *blip_new(int sample_count);
void blip_set_rates(blip_t *, double clock_rate, double sample_rate);
void blip_clear(blip_t *);
void blip_add_delta(blip_t *, unsigned int clock_time, int delta);
void blip_add_delta_fast(blip_t *, unsigned int clock_time, int delta);
int blip_clocks_needed(const blip_t *, int sample_count);
void blip_end_frame(blip_t *, unsigned int clock_duration);
int blip_samples_avail(const blip_t *);
int blip_read_samples(blip_t *, short out[], int count, int stereo);
void blip_delete(blip_t *);

// mGBA's header promises callers these limits.
#define MAX_RATIO 0x100000   // clocks per output sample
#define MAX_FRAME 4000       // samples produced by one frame

// --- Implementation ---

#define FRAC_BITS 32
#define KERNEL_TAPS 16       // output samples each step is spread across
#define PHASE_BITS 6
#define PHASES (1 << PHASE_BITS)
#define KERNEL_SHIFT 15      // kernel weights sum to 1 << KERNEL_SHIFT
#define HIGHPASS_SHIFT 9     // DC removal; larger = lower cutoff
#define PADDING (KERNEL_TAPS + 2)

struct blip_t {
    uint64_t factor;     // output samples per clock, in 32.32 fixed point
    uint64_t offset;     // position of the current frame's clock 0 in the buffer, 32.32
    int64_t integrator;  // running sum of the difference buffer, scaled by 2^KERNEL_SHIFT
    int capacity;        // samples the caller asked for
    int64_t *buffer;     // capacity + PADDING differences
};

static int32_t kernel[PHASES + 1][KERNEL_TAPS];
static int kernel_ready = 0;

// Blackman-windowed sinc, cut off a little below the output Nyquist rate.
static void build_kernel(void) {
    const double cutoff = 0.45; // fraction of the output sample rate
    const double center = KERNEL_TAPS / 2.0;
    for (int phase = 0; phase <= PHASES; ++phase) {
        double weights[KERNEL_TAPS];
        double sum = 0;
        double shift = (double) phase / PHASES;
        for (int tap = 0; tap < KERNEL_TAPS; ++tap) {
            double x = tap + 1 - shift - center;   // distance from the step, in samples
            double sinc = x == 0 ? 2 * cutoff : sin(2 * M_PI * cutoff * x) / (M_PI * x);
            double w = (x + center) / KERNEL_TAPS; // 0..1 across the window
            double window = 0.42 - 0.5 * cos(2 * M_PI * w) + 0.08 * cos(4 * M_PI * w);
            if (w <= 0 || w >= 1) {
                window = 0;
            }
            weights[tap] = sinc * window;
            sum += weights[tap];
        }
        // Normalise so every phase passes a step at exactly unit height.
        int32_t total = 0;
        int peak = 0;
        for (int tap = 0; tap < KERNEL_TAPS; ++tap) {
            kernel[phase][tap] = (int32_t) lround(weights[tap] / sum * (1 << KERNEL_SHIFT));
            total += kernel[phase][tap];
            if (kernel[phase][tap] > kernel[phase][peak]) {
                peak = tap;
            }
        }
        kernel[phase][peak] += (1 << KERNEL_SHIFT) - total;
    }
    kernel_ready = 1;
}

blip_t *blip_new(int sample_count) {
    if (sample_count < 0) {
        return NULL;
    }
    if (!kernel_ready) {
        build_kernel();
    }
    blip_t *b = calloc(1, sizeof(blip_t));
    if (!b) {
        return NULL;
    }
    b->capacity = sample_count;
    b->buffer = calloc((size_t) sample_count + PADDING, sizeof(int64_t));
    if (!b->buffer) {
        free(b);
        return NULL;
    }
    blip_set_rates(b, MAX_RATIO, 1);
    blip_clear(b);
    return b;
}

void blip_delete(blip_t *b) {
    if (b) {
        free(b->buffer);
        free(b);
    }
}

void blip_set_rates(blip_t *b, double clock_rate, double sample_rate) {
    double factor = sample_rate / clock_rate * (double) (1ULL << FRAC_BITS);
    b->factor = (uint64_t) ceil(factor);
}

void blip_clear(blip_t *b) {
    b->offset = 0;
    b->integrator = 0;
    memset(b->buffer, 0, ((size_t) b->capacity + PADDING) * sizeof(int64_t));
}

int blip_samples_avail(const blip_t *b) {
    return (int) (b->offset >> FRAC_BITS);
}

int blip_clocks_needed(const blip_t *b, int sample_count) {
    uint64_t target = (uint64_t) (blip_samples_avail(b) + sample_count) << FRAC_BITS;
    if (target <= b->offset) {
        return 0;
    }
    return (int) ((target - b->offset + b->factor - 1) / b->factor);
}

void blip_end_frame(blip_t *b, unsigned int clock_duration) {
    b->offset += (uint64_t) clock_duration * b->factor;
    // Callers must read samples often enough; clamp rather than write past the end.
    uint64_t limit = (uint64_t) b->capacity << FRAC_BITS;
    if (b->offset > limit) {
        b->offset = limit;
    }
}

void blip_add_delta(blip_t *b, unsigned int clock_time, int delta) {
    if (!delta) {
        return;
    }
    uint64_t position = b->offset + (uint64_t) clock_time * b->factor;
    size_t index = (size_t) (position >> FRAC_BITS);
    if (index + KERNEL_TAPS > (size_t) b->capacity + PADDING) {
        return; // Too far past the end of the buffer; drop rather than overflow.
    }
    unsigned phase = (unsigned) (position >> (FRAC_BITS - PHASE_BITS)) & (PHASES - 1);
    const int32_t *weights = kernel[phase];
    int64_t *out = b->buffer + index;
    for (int tap = 0; tap < KERNEL_TAPS; ++tap) {
        out[tap] += (int64_t) weights[tap] * delta;
    }
}

void blip_add_delta_fast(blip_t *b, unsigned int clock_time, int delta) {
    // mGBA calls this one. Full quality is cheap enough on iPhone.
    blip_add_delta(b, clock_time, delta);
}

int blip_read_samples(blip_t *b, short out[], int count, int stereo) {
    int available = blip_samples_avail(b);
    if (count > available) {
        count = available;
    }
    if (count <= 0) {
        return 0;
    }
    int step = stereo ? 2 : 1;
    int64_t sum = b->integrator;
    for (int i = 0; i < count; ++i) {
        sum += b->buffer[i];
        int64_t sample = sum >> KERNEL_SHIFT;
        if (sample > INT16_MAX) {
            sample = INT16_MAX;
        } else if (sample < INT16_MIN) {
            sample = INT16_MIN;
        }
        out[i * step] = (short) sample;
        sum -= sum >> HIGHPASS_SHIFT;
    }
    b->integrator = sum;

    // Drop the samples we read; keep the tail where later steps already landed.
    size_t remaining = (size_t) b->capacity + PADDING - (size_t) count;
    memmove(b->buffer, b->buffer + count, remaining * sizeof(int64_t));
    memset(b->buffer + remaining, 0, (size_t) count * sizeof(int64_t));
    b->offset -= (uint64_t) count << FRAC_BITS;
    return count;
}
