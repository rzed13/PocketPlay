// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// Optional Game Boy / Game Boy Color backend on top of SameBoy's core
// (Expat licence, https://sameboy.github.io), built from Core/ only by
// scripts/build-sameboy.sh. Boot ROMs are SameBoy's own open-source ones,
// assembled from BootROMs/ and bundled in the app.
//
// Battery saves use the same .sav layout as mGBA: cartridge RAM followed,
// for MBC3 clock carts, by the 48-byte VBA/BGB clock record, so a game can
// switch cores and keep both its save and its clock.

#include <sameboy/pocketplay_config.h>
#include <sameboy/gb.h>

#include "EmuCoreSameBoy.h"

#include <fcntl.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

#define SB_MAX_WIDTH  256   // SGB border size; the border is switched off
#define SB_MAX_HEIGHT 224
#define SB_AUDIO_FRAMES 8192 // stereo frames buffered between reads
// Write the battery save this many frames after the game last changed it.
#define SB_SAVE_DELAY_FRAMES 30

struct SBCore {
    GB_gameboy_t *gb;
    uint32_t *pixels;
    unsigned width;
    unsigned height;
    unsigned sample_rate;
    char *save_path;
    char *boot_rom_dir;
    int save_countdown;   // frames until a pending battery write; -1 = none

    int16_t audio[SB_AUDIO_FRAMES * 2];
    size_t audio_read;    // ring positions, in stereo frames
    size_t audio_count;

    uint8_t cart_type;    // header byte 0x147
    float rumble;         // strongest rumble since sb_take_rumble
};

static void set_error(char *error, size_t len, const char *message) {
    if (error && len > 0) {
        snprintf(error, len, "%s", message);
    }
}

static uint8_t *read_file(const char *path, size_t *size) {
    *size = 0;
    FILE *f = fopen(path, "rb");
    if (!f) {
        return NULL;
    }
    uint8_t *data = NULL;
    if (fseek(f, 0, SEEK_END) == 0) {
        long length = ftell(f);
        if (length > 0 && fseek(f, 0, SEEK_SET) == 0) {
            data = malloc((size_t) length);
            if (data && fread(data, 1, (size_t) length, f) == (size_t) length) {
                *size = (size_t) length;
            } else {
                free(data);
                data = NULL;
            }
        }
    }
    fclose(f);
    return data;
}

/// Writes through a temporary file and renames it, so a crash mid-write
/// never leaves a half-written save behind.
static bool write_file_atomically(const char *path, const uint8_t *data, size_t size) {
    size_t len = strlen(path) + 8;
    char *temp = malloc(len);
    if (!temp) {
        return false;
    }
    snprintf(temp, len, "%s.write", path);
    bool ok = false;
    int fd = open(temp, O_WRONLY | O_CREAT | O_TRUNC, 0666);
    if (fd >= 0) {
        ok = write(fd, data, size) == (ssize_t) size && fsync(fd) == 0;
        close(fd);
        ok = ok && rename(temp, path) == 0;
        if (!ok) {
            unlink(temp);
        }
    }
    free(temp);
    return ok;
}

// MARK: Callbacks

static uint32_t rgb_encode(GB_gameboy_t *gb, uint8_t r, uint8_t g, uint8_t b) {
    (void) gb;
    // R,G,B,X bytes in memory, as the app expects.
    return (uint32_t) r | ((uint32_t) g << 8) | ((uint32_t) b << 16) | 0xFF000000u;
}

static void audio_sample(GB_gameboy_t *gb, GB_sample_t *sample) {
    SBCore *sb = GB_get_user_data(gb);
    if (sb->audio_count == SB_AUDIO_FRAMES) {
        // Nobody is reading (paused audio): drop the oldest frame.
        sb->audio_read = (sb->audio_read + 1) % SB_AUDIO_FRAMES;
        sb->audio_count--;
    }
    size_t write = (sb->audio_read + sb->audio_count) % SB_AUDIO_FRAMES;
    sb->audio[write * 2] = sample->left;
    sb->audio[write * 2 + 1] = sample->right;
    sb->audio_count++;
}

static const char *boot_rom_name(GB_boot_rom_t type) {
    switch (type) {
    case GB_BOOT_ROM_DMG_0:
    case GB_BOOT_ROM_DMG:   return "dmg_boot";
    case GB_BOOT_ROM_MGB:   return "mgb_boot";
    case GB_BOOT_ROM_SGB:   return "sgb_boot";
    case GB_BOOT_ROM_SGB2:  return "sgb2_boot";
    case GB_BOOT_ROM_CGB_0: return "cgb0_boot";
    case GB_BOOT_ROM_CGB:
    case GB_BOOT_ROM_CGB_E: return "cgb_boot";
    case GB_BOOT_ROM_AGB_0:
    case GB_BOOT_ROM_AGB:   return "agb_boot";
    }
    return "dmg_boot";
}

static void load_boot_rom(GB_gameboy_t *gb, GB_boot_rom_t type) {
    SBCore *sb = GB_get_user_data(gb);
    if (!sb->boot_rom_dir) {
        return;
    }
    char path[1024];
    snprintf(path, sizeof(path), "%s/%s.bin", sb->boot_rom_dir, boot_rom_name(type));
    size_t size;
    uint8_t *data = read_file(path, &size);
    if (data) {
        GB_load_boot_rom_from_buffer(gb, data, size);
        free(data);
    }
}

static void rumble_changed(GB_gameboy_t *gb, double amplitude) {
    SBCore *sb = GB_get_user_data(gb);
    if (amplitude > sb->rumble) sb->rumble = (float) amplitude;
}

// MARK: Lifecycle

SBCore *sb_create(const char *rom_path, const char *save_path, const char *boot_rom_dir,
                  unsigned audio_sample_rate, char *error, size_t error_len) {
    size_t rom_size;
    uint8_t *rom = read_file(rom_path, &rom_size);
    if (!rom) {
        set_error(error, error_len, "Could not open the game file.");
        return NULL;
    }
    if (rom_size < 0x150) {
        free(rom);
        set_error(error, error_len, "This file is not a supported game.");
        return NULL;
    }

    SBCore *sb = calloc(1, sizeof(SBCore));
    uint32_t *pixels = calloc(SB_MAX_WIDTH * SB_MAX_HEIGHT, sizeof(uint32_t));
    GB_gameboy_t *gb = GB_alloc();
    if (!sb || !pixels || !gb) {
        free(sb);
        free(pixels);
        if (gb) GB_dealloc(gb);
        free(rom);
        set_error(error, error_len, "Out of memory.");
        return NULL;
    }
    sb->gb = gb;
    sb->pixels = pixels;
    sb->save_countdown = -1;
    sb->boot_rom_dir = boot_rom_dir ? strdup(boot_rom_dir) : NULL;
    sb->save_path = save_path ? strdup(save_path) : NULL;
    sb->sample_rate = audio_sample_rate ? audio_sample_rate : 48000;

    // Colour games run on a Game Boy Color; the rest on the original
    // Game Boy, which is what mGBA picks for them too.
    bool color = (rom[0x143] & 0x80) != 0;
    sb->cart_type = rom[0x147];
    GB_init(gb, color ? GB_MODEL_CGB_E : GB_MODEL_DMG_B);
    GB_set_user_data(gb, sb);
    GB_set_boot_rom_load_callback(gb, load_boot_rom);
    GB_set_rgb_encode_callback(gb, rgb_encode);
    GB_set_border_mode(gb, GB_BORDER_NEVER);
    GB_set_pixels_output(gb, pixels);
    // Raw colours, like mGBA; display shaders handle LCD colour correction.
    GB_set_color_correction_mode(gb, GB_COLOR_CORRECTION_DISABLED);
    GB_set_sample_rate(gb, sb->sample_rate);
    GB_apu_set_sample_callback(gb, audio_sample);
    GB_set_highpass_filter_mode(gb, GB_HIGHPASS_ACCURATE);
    GB_set_rtc_mode(gb, GB_RTC_MODE_SYNC_TO_HOST);
    GB_set_rumble_mode(gb, GB_RUMBLE_CARTRIDGE_ONLY);
    GB_set_rumble_callback(gb, rumble_changed);

    GB_load_rom_from_buffer(gb, rom, rom_size);
    free(rom);

    if (sb->save_path) {
        size_t save_size;
        uint8_t *save = read_file(sb->save_path, &save_size);
        if (save) {
            GB_load_battery_from_buffer(gb, save, save_size);
            free(save);
        }
    }

    GB_reset(gb);
    sb->width = GB_get_screen_width(gb);
    sb->height = GB_get_screen_height(gb);
    return sb;
}

void sb_destroy(SBCore *sb) {
    if (!sb) {
        return;
    }
    sb_flush_save(sb);
    GB_free(sb->gb);
    GB_dealloc(sb->gb);
    free(sb->pixels);
    free(sb->save_path);
    free(sb->boot_rom_dir);
    free(sb);
}

bool sb_flush_save(SBCore *sb) {
    if (!sb || !sb->save_path) {
        return false;
    }
    int size = GB_save_battery_size(sb->gb);
    if (size <= 0) {
        return false;
    }
    uint8_t *data = malloc((size_t) size);
    bool ok = data && GB_save_battery_to_buffer(sb->gb, data, (size_t) size) == 0
        && write_file_atomically(sb->save_path, data, (size_t) size);
    free(data);
    if (ok) {
        sb->save_countdown = -1;
        GB_clear_battery_dirty(sb->gb);
    }
    return ok;
}

// MARK: Running

void sb_game_title(const SBCore *sb, char *out, size_t out_len) {
    char title[17] = { 0 };
    GB_get_rom_title(sb->gb, title);
    snprintf(out, out_len, "%s", title);
}

void sb_video_size(const SBCore *sb, unsigned *width, unsigned *height) {
    *width = sb->width;
    *height = sb->height;
}

const uint32_t *sb_framebuffer(const SBCore *sb) {
    return sb->pixels;
}

size_t sb_video_stride(const SBCore *sb) {
    return sb->width; // SameBoy writes rows back to back
}

double sb_frames_per_second(const SBCore *sb) {
    return GB_get_usual_frame_rate(sb->gb);
}

void sb_set_keys(SBCore *sb, uint32_t keys) {
    GB_key_mask_t mask = 0;
    if (keys & EmuKeyA)      mask |= GB_KEY_A_MASK;
    if (keys & EmuKeyB)      mask |= GB_KEY_B_MASK;
    if (keys & EmuKeySelect) mask |= GB_KEY_SELECT_MASK;
    if (keys & EmuKeyStart)  mask |= GB_KEY_START_MASK;
    if (keys & EmuKeyRight)  mask |= GB_KEY_RIGHT_MASK;
    if (keys & EmuKeyLeft)   mask |= GB_KEY_LEFT_MASK;
    if (keys & EmuKeyUp)     mask |= GB_KEY_UP_MASK;
    if (keys & EmuKeyDown)   mask |= GB_KEY_DOWN_MASK;
    GB_set_key_mask(sb->gb, mask);
}

void sb_run_frame(SBCore *sb) {
    GB_run_frame(sb->gb);
    // Like mGBA, write the battery save shortly after the game stops
    // changing it, rather than on every write.
    if (GB_get_battery_dirty(sb->gb)) {
        GB_clear_battery_dirty(sb->gb);
        sb->save_countdown = SB_SAVE_DELAY_FRAMES;
    } else if (sb->save_countdown > 0 && --sb->save_countdown == 0) {
        sb_flush_save(sb);
    }
}

void sb_reset(SBCore *sb) {
    GB_reset(sb->gb);
}

void sb_set_speed(SBCore *sb, unsigned multiplier) {
    // Same idea as the mGBA path: at N times speed, make audio at 1/N of the
    // output rate so the stream stays continuous.
    if (multiplier < 1) {
        multiplier = 1;
    }
    GB_set_sample_rate(sb->gb, sb->sample_rate / multiplier);
}

size_t sb_read_audio(SBCore *sb, int16_t *out, size_t max_frames) {
    size_t frames = sb->audio_count < max_frames ? sb->audio_count : max_frames;
    for (size_t i = 0; i < frames; i++) {
        size_t at = (sb->audio_read + i) % SB_AUDIO_FRAMES;
        out[i * 2] = sb->audio[at * 2];
        out[i * 2 + 1] = sb->audio[at * 2 + 1];
    }
    sb->audio_read = (sb->audio_read + frames) % SB_AUDIO_FRAMES;
    sb->audio_count -= frames;
    return frames;
}

// MARK: Save states

bool sb_save_state(SBCore *sb, const char *path) {
    size_t size = GB_get_save_state_size(sb->gb);
    uint8_t *data = malloc(size);
    if (!data) {
        return false;
    }
    GB_save_state_to_buffer(sb->gb, data);
    bool ok = write_file_atomically(path, data, size);
    free(data);
    return ok;
}

bool sb_load_state(SBCore *sb, const char *path) {
    size_t size;
    uint8_t *data = read_file(path, &size);
    if (!data) {
        return false;
    }
    bool ok = GB_load_state_from_buffer(sb->gb, data, size) == 0;
    free(data);
    if (ok) {
        sb->width = GB_get_screen_width(sb->gb);
        sb->height = GB_get_screen_height(sb->gb);
    }
    return ok;
}

uint8_t *sb_save_state_to_memory(SBCore *sb, size_t *size) {
    *size = GB_get_save_state_size(sb->gb);
    uint8_t *data = malloc(*size);
    if (!data) { *size = 0; return NULL; }
    GB_save_state_to_buffer(sb->gb, data);
    return data;
}

bool sb_load_state_from_memory(SBCore *sb, const uint8_t *data, size_t size) {
    bool ok = GB_load_state_from_buffer(sb->gb, data, size) == 0;
    if (ok) {
        sb->width = GB_get_screen_width(sb->gb);
        sb->height = GB_get_screen_height(sb->gb);
    }
    return ok;
}

/// GameShark (01VVAAAA) and Game Genie (XXX-YYY[-ZZZ]) codes, a line each.
void sb_set_cheats(SBCore *sb, const char *const *cheats, size_t count, bool *accepted) {
    GB_remove_all_cheats(sb->gb);
    for (size_t i = 0; i < count; i++) {
        char *copy = strdup(cheats[i] ? cheats[i] : "");
        char *rest = copy;
        bool ok = true, any = false;
        for (char *line = strsep(&rest, "\n"); line; line = strsep(&rest, "\n")) {
            while (*line == ' ' || *line == '\t' || *line == '\r') line++;
            size_t length = strlen(line);
            while (length && (line[length - 1] == ' ' || line[length - 1] == '\r' || line[length - 1] == '\t')) line[--length] = 0;
            if (!length) continue;
            any = true;
            ok = GB_import_cheat(sb->gb, line, "", true) != NULL && ok;
        }
        free(copy);
        if (accepted) accepted[i] = ok && any;
    }
    GB_set_cheats_enabled(sb->gb, true);
}

const char *sb_version(void) {
    return POCKETPLAY_SAMEBOY_VERSION;
}

// MARK: Cartridge hardware

uint32_t sb_sensors(const SBCore *sb) {
    uint32_t sensors = 0;
    if (sb->cart_type == 0x22) sensors |= 1 << 0;                       // MBC7: tilt
    if (sb->cart_type >= 0x1C && sb->cart_type <= 0x1E) sensors |= 1 << 2; // MBC5 + rumble
    return sensors;
}

void sb_set_motion(SBCore *sb, float x, float y) {
    // SameBoy reads these in g; its x runs the other way to the screen's.
    GB_set_accelerometer_values(sb->gb, -x, y);
}

float sb_take_rumble(SBCore *sb) {
    float level = sb->rumble;
    sb->rumble = 0;
    return level;
}
