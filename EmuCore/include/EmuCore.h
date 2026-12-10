// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// EmuCore: a small C API over the emulation cores that the Swift app talks
// to: mGBA (MPL 2.0) for Game Boy and Game Boy Advance, optionally SameBoy
// (Expat) for Game Boy and Game Boy Color, and bsnes (GPL-3.0-or-later) for
// the SNES. Swift never touches any core's structs.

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
    EmuPlatformSNES = 3,
    EmuPlatformNDS = 4,
    EmuPlatform3DS = 5,
} EmuPlatform;

// Button bitmask. The first ten match mGBA's key order, which GB and GBA
// cores share; X and Y are the SNES's extra face buttons.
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
    EmuKeyX      = 1 << 10,
    EmuKeyY      = 1 << 11,
} EmuKey;

/// Which emulation core runs a game.
typedef enum {
    EmuCoreMGBA = 0,
    EmuCoreSameBoy = 1,   // Game Boy and Game Boy Color only
    EmuCoreBSNES = 2,     // SNES only
    EmuCoreMelonDS = 3,   // DS only
    EmuCoreAzahar = 4,    // 3DS only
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
/// SNES games always run on bsnes and DS games on melonDS, whichever core is asked for.
EmuCore *emu_create_with_core(EmuCoreKind kind,
                              const char *rom_path, const char *save_path,
                              const char *boot_rom_dir,
                              unsigned audio_sample_rate,
                              char *error, size_t error_len);
void emu_destroy(EmuCore *core);

/// DS settings, used by the next emu_create: where the console's built
/// firmware is kept, the DNS server its Wi-Fi uses (a.b.c.d as four bytes,
/// 0 for the access point's own), and whether Wi-Fi reaches the internet.
void emu_set_ds_options(const char *firmware_path, uint32_t dns_server, bool wifi);
/// DS: a touch on the bottom screen, in its pixels (0-255, 0-191), and its release.
/// Where 3DS games keep the emulated SD card and system data (shared by all
/// 3DS games); used by games opened after this call.
void emu_set_3ds_options(const char *user_dir);
/// 3DS: how many times the console's resolution games are drawn at (1-3), used by
/// games opened after this call. Higher is sharper and costs GPU time.
void emu_set_3ds_resolution(unsigned factor);

/// Tests a 3DS save's file steps and PocketPlay's packing in `user_dir` (see n3ds_self_test_saves).
bool emu_3ds_self_test_saves(const char *user_dir, char *report, size_t report_len);
/// The 3DS circle pad, -1...1 on each axis (up is positive y). Other systems ignore it.
void emu_set_analog(EmuCore *core, float x, float y);
void emu_touch(EmuCore *core, int x, int y);
void emu_release_touch(EmuCore *core);
/// DS firmware housekeeping, used without a game running.
bool emu_ds_prepare_firmware(const char *firmware_path);
bool emu_ds_reset_online_settings(const char *firmware_path);

/// The core actually running this game.
EmuCoreKind emu_core_kind(const EmuCore *core);

EmuPlatform emu_platform(const EmuCore *core);
void emu_game_title(const EmuCore *core, char *out, size_t out_len);

/// Visible screen size: 160x144 for GB/GBC, 240x160 for GBA, 256x224 for SNES.
void emu_video_size(const EmuCore *core, unsigned *width, unsigned *height);
/// Pixels are 32-bit, laid out as R,G,B,X bytes in memory.
/// Row stride is `emu_video_stride` pixels.
const uint32_t *emu_framebuffer(const EmuCore *core);
size_t emu_video_stride(const EmuCore *core);

/// Native frame rate (about 59.73 fps for the handhelds, 60.1 or 50 for SNES).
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

/// Save states, stored as files the app manages.
bool emu_save_state(EmuCore *core, const char *path);
bool emu_load_state(EmuCore *core, const char *path);

/// A state in memory, for rewind: a buffer from malloc (free it with free())
/// and its length, or NULL. The battery save isn't in it. 3DS: always NULL.
uint8_t *emu_save_state_to_memory(EmuCore *core, size_t *size);
bool emu_load_state_from_memory(EmuCore *core, const uint8_t *data, size_t size);

/// Replaces the game's active cheats. Each entry is one cheat (one or more
/// codes, a line each), in the form the console's cheat devices use: GameShark
/// and Game Genie for Game Boy; GameShark, Action Replay and CodeBreaker for
/// GBA (told apart by mGBA); "address=value" and "address=compare?value" for
/// the SNES (the app decodes Game Genie and Pro Action Replay); Action Replay
/// for the DS. `accepted[i]` (if given) says whether entry i could be read.
/// 3DS games have no cheats here.
void emu_set_cheats(EmuCore *core, const char *const *cheats, size_t count, bool *accepted);

// MARK: Cartridge hardware

/// Extra hardware in a game's cartridge (or, for the DS, its add-on slot).
typedef enum {
    EmuSensorTilt   = 1 << 0,   // GBA tilt sensor, Game Boy MBC7 accelerometer
    EmuSensorGyro   = 1 << 1,   // GBA gyro sensor (turning the console)
    EmuSensorRumble = 1 << 2,   // GBA and Game Boy rumble carts, DS Rumble Pak
    EmuSensorMic    = 1 << 3,   // the DS microphone
} EmuSensor;

/// The hardware this game uses, as EmuSensor bits. Known once the game is loaded.
uint32_t emu_sensors(const EmuCore *core);
/// The phone's motion for the game's sensors. `x` and `y` are gravity across
/// the game screen in g (right and up positive, 0 when held level); `turn` is
/// the turning rate about the screen in radians a second (anticlockwise positive).
void emu_set_motion(EmuCore *core, float x, float y, float turn);
/// How much the game ran its rumble motor since the last call, 0 to 1.
float emu_take_rumble(EmuCore *core);
/// DS: sound for the microphone, mono 16-bit at about 48 kHz.
void emu_feed_mic(EmuCore *core, const int16_t *samples, size_t count);
/// DS: blowing into the microphone (noise in place of any real sound) while true.
void emu_set_mic_blow(EmuCore *core, bool blowing);
/// DS: plug a Rumble Pak into the add-on slot of the next game opened.
void emu_set_ds_rumble_pak(bool plugged);

#ifdef __cplusplus
}
#endif

#endif
