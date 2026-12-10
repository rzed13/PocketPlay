// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// The DS core: melonDS (GPL-3.0-or-later) behind a small C API, built by
// scripts/build-melonds.sh into Vendor/melonDS.xcframework. Only these
// functions are visible outside the library. melonDS runs as an interpreter
// with its software renderer and its own free BIOS replacement; no JIT, and
// no console BIOS or firmware files are needed.

#ifndef EMUCORE_NDS_H
#define EMUCORE_NDS_H

#include <stdbool.h>
#include <stddef.h>
#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct NDSCore NDSCore;

/// Buttons, in EmuCore's key bits (EmuKeyA ... EmuKeyY).
enum {
    NDSKeyA = 1 << 0, NDSKeyB = 1 << 1, NDSKeySelect = 1 << 2, NDSKeyStart = 1 << 3,
    NDSKeyRight = 1 << 4, NDSKeyLeft = 1 << 5, NDSKeyUp = 1 << 6, NDSKeyDown = 1 << 7,
    NDSKeyR = 1 << 8, NDSKeyL = 1 << 9, NDSKeyX = 1 << 10, NDSKeyY = 1 << 11,
};

/// The screens are 256x192 each; the frame holds the top one above the bottom one.
enum { NDSScreenWidth = 256, NDSScreenHeight = 192 };

const char *nds_version(void);

/// Settings for the console's own memory (its "firmware"). PocketPlay never
/// uses a real console's firmware: it builds one, keeps it at `firmware_path`
/// (so the online ID a game registers survives), and sets the owner's name and
/// the Wi-Fi connection's DNS server on every start.
typedef struct {
    /// Where the built firmware is kept. NULL: build a fresh one each time.
    const char *firmware_path;
    /// The DNS server the console's Wi-Fi uses, as four bytes (a.b.c.d), or 0
    /// to take the one the emulated access point hands out.
    uint32_t dns_server;
    /// Wi-Fi on: the emulated access point reaches the internet through the
    /// device's own connection.
    bool wifi;
    /// A Rumble Pak in the add-on slot.
    bool rumble_pak;
} NDSOptions;

/// Loads a game (.nds) and its save (`save_path`, created when the game first saves).
NDSCore *nds_create(const char *rom_path, const char *save_path, const NDSOptions *options,
                    unsigned sample_rate, char *error, size_t error_len);
void nds_destroy(NDSCore *core);

void nds_game_title(const NDSCore *core, char *out, size_t out_len);
/// 256x384: the top screen, then the bottom one. R,G,B,X bytes per pixel.
const uint32_t *nds_framebuffer(const NDSCore *core);
double nds_frames_per_second(const NDSCore *core);

void nds_set_keys(NDSCore *core, uint32_t keys);
/// A touch on the bottom screen, in its own pixels (0-255, 0-191).
void nds_touch(NDSCore *core, int x, int y);
void nds_release_touch(NDSCore *core);
void nds_set_lid_closed(NDSCore *core, bool closed);
/// Microphone sound, mono 16-bit at about 48 kHz; taken by the game as it runs.
void nds_mic_feed(NDSCore *core, const int16_t *samples, size_t count);
/// Blowing into the microphone: noise in place of the fed sound while true.
void nds_mic_blow(NDSCore *core, bool blowing);
/// How many times the Rumble Pak buzzed since the last call.
unsigned nds_take_rumble(NDSCore *core);
void nds_run_frame(NDSCore *core);
void nds_reset(NDSCore *core);
void nds_set_speed(NDSCore *core, unsigned multiplier);
size_t nds_read_audio(NDSCore *core, int16_t *out, size_t max_frames);

bool nds_flush_save(NDSCore *core);
bool nds_save_state(NDSCore *core, const char *path);
bool nds_load_state(NDSCore *core, const char *path);
uint8_t *nds_save_state_to_memory(NDSCore *core, size_t *size);
bool nds_load_state_from_memory(NDSCore *core, const uint8_t *data, size_t size);
/// Action Replay DS codes: pairs of 8-digit hex words, any spacing.
void nds_set_cheats(NDSCore *core, const char *const *cheats, size_t count, bool *accepted);

/// Builds a firmware at `path` if there's none yet; true if one is there after.
bool nds_prepare_firmware(const char *path);
/// The online settings in the firmware at `path` (all three connections and
/// the ID games registered), cleared; true if they were.
bool nds_reset_online_settings(const char *path);

#ifdef __cplusplus
}
#endif

#endif
