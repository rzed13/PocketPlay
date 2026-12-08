// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-2.0-or-later

// EmuCore implementation on top of mGBA (MPL 2.0, https://mgba.io).
// mGBA writes battery saves itself through the VFile we hand it, and the
// GBA core uses its built-in high-level BIOS, so no BIOS file is needed.

#include "EmuCore.h"
#include "EmuCoreSameBoy.h"

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

#include <mgba/core/core.h>
#include <mgba/core/serialize.h>
#include <mgba/core/version.h>
#include <mgba/internal/gb/gb.h>
#include <mgba/internal/gb/io.h>
#include <mgba/internal/gb/video.h>
#include <mgba-util/vfs.h>

// Audio resampling is our own code (BandlimitedSynth.c), not mGBA's blip_buf.
struct blip_t;
void blip_set_rates(struct blip_t *, double clock_rate, double sample_rate);
int blip_samples_avail(const struct blip_t *);
int blip_read_samples(struct blip_t *, short out[], int count, int stereo);

// Big enough for either system: GBA is 240x160, GB/GBC (with SGB border) up to 256x224.
#define MAX_WIDTH  256
#define MAX_HEIGHT 224
#define AUDIO_BUFFER_SAMPLES 2048

struct EmuCore {
    SBCore *sb;        // set when SameBoy runs the game; every call goes there
    struct mCore *core;
    color_t *video;
    unsigned width;
    unsigned height;
    double sample_rate;
    char *save_path;   // battery save file, for emu_flush_save
};

static bool sgb_games_as_dmg = false;

void emu_set_sgb_games_as_dmg(bool enabled) {
    sgb_games_as_dmg = enabled;
}

static void set_error(char *error, size_t len, const char *message) {
    if (error && len > 0) {
        snprintf(error, len, "%s", message);
    }
}

EmuPlatform emu_detect_platform(const char *rom_path) {
    struct VFile *vf = VFileOpen(rom_path, O_RDONLY);
    if (!vf) {
        return EmuPlatformUnknown;
    }
    enum mPlatform platform = mCoreIsCompatible(vf);
    vf->close(vf);
    switch (platform) {
    case mPLATFORM_GBA: return EmuPlatformGBA;
    case mPLATFORM_GB:  return EmuPlatformGB;
    default:            return EmuPlatformUnknown;
    }
}

const char *emu_core_name(EmuCoreKind kind) {
    return kind == EmuCoreSameBoy ? "SameBoy" : "mGBA";
}

const char *emu_core_version(EmuCoreKind kind) {
    return kind == EmuCoreSameBoy ? sb_version() : projectVersion;
}

EmuCoreKind emu_core_kind(const EmuCore *emu) {
    return emu->sb ? EmuCoreSameBoy : EmuCoreMGBA;
}

EmuCore *emu_create_with_core(EmuCoreKind kind,
                              const char *rom_path, const char *save_path,
                              const char *boot_rom_dir,
                              unsigned audio_sample_rate,
                              char *error, size_t error_len) {
    if (kind == EmuCoreSameBoy && emu_detect_platform(rom_path) == EmuPlatformGB) {
        SBCore *sb = sb_create(rom_path, save_path, boot_rom_dir, audio_sample_rate, error, error_len);
        if (!sb) {
            return NULL;
        }
        EmuCore *emu = calloc(1, sizeof(EmuCore));
        if (!emu) {
            sb_destroy(sb);
            set_error(error, error_len, "Out of memory.");
            return NULL;
        }
        emu->sb = sb;
        return emu;
    }
    return emu_create(rom_path, save_path, audio_sample_rate, error, error_len);
}

EmuCore *emu_create(const char *rom_path, const char *save_path,
                    unsigned audio_sample_rate,
                    char *error, size_t error_len) {
    struct VFile *rom = VFileOpen(rom_path, O_RDONLY);
    if (!rom) {
        set_error(error, error_len, "Could not open the game file.");
        return NULL;
    }

    struct mCore *core = mCoreFindVF(rom);
    if (!core) {
        rom->close(rom);
        set_error(error, error_len, "This file is not a supported game.");
        return NULL;
    }

    EmuCore *emu = calloc(1, sizeof(EmuCore));
    color_t *video = calloc(MAX_WIDTH * MAX_HEIGHT, sizeof(color_t));
    if (!emu || !video) {
        free(emu);
        free(video);
        rom->close(rom);
        set_error(error, error_len, "Out of memory.");
        return NULL;
    }

    mCoreInitConfig(core, NULL);
    if (!core->init(core)) {
        mCoreConfigDeinit(&core->config);
        free(emu);
        free(video);
        rom->close(rom);
        set_error(error, error_len, "The emulator core failed to start.");
        return NULL;
    }

    // Never look for a real BIOS: the App Store build ships none.
    // Volume must be set: mCoreLoadConfig copies it into the core's master
    // volume, and the zero default made every game silent.
    struct mCoreOptions opts = { .useBios = false, .skipBios = true, .volume = 0x100 };
    mCoreConfigLoadDefaults(&core->config, &opts);
    // Game Boy games that support the Super Game Boy would otherwise draw its
    // big decorative border around the picture; show just the game screen.
    mCoreConfigSetDefaultIntValue(&core->config, "sgb.borders", 0);
    if (sgb_games_as_dmg) {
        mCoreConfigSetDefaultValue(&core->config, "sgb.model", "DMG");
    }
    mCoreLoadConfig(core);

    core->setVideoBuffer(core, video, MAX_WIDTH);
    core->setAudioBufferSize(core, AUDIO_BUFFER_SAMPLES);
    double rate = audio_sample_rate ? (double) audio_sample_rate : 48000.0;
    emu->sample_rate = rate;
    blip_set_rates(core->getAudioChannel(core, 0), core->frequency(core), rate);
    blip_set_rates(core->getAudioChannel(core, 1), core->frequency(core), rate);

    if (!core->loadROM(core, rom)) {
        rom->close(rom);
        mCoreConfigDeinit(&core->config);
        core->deinit(core);
        free(emu);
        free(video);
        set_error(error, error_len, "The game could not be loaded.");
        return NULL;
    }

    if (save_path) {
        struct VFile *save = VFileOpen(save_path, O_CREAT | O_RDWR);
        if (save && !core->loadSave(core, save)) {
            save->close(save);
        }
    }

    core->reset(core);
    core->desiredVideoDimensions(core, &emu->width, &emu->height);

    emu->core = core;
    emu->video = video;
    emu->save_path = save_path ? strdup(save_path) : NULL;
    return emu;
}

void emu_destroy(EmuCore *emu) {
    if (!emu) {
        return;
    }
    if (emu->sb) {
        sb_destroy(emu->sb);
        free(emu);
        return;
    }
    // unloadROM closes the save VFile, which syncs it to disk.
    emu->core->unloadROM(emu->core);
    mCoreConfigDeinit(&emu->core->config);
    emu->core->deinit(emu->core);
    free(emu->video);
    free(emu->save_path);
    free(emu);
}

bool emu_flush_save(EmuCore *emu) {
    if (emu && emu->sb) {
        return sb_flush_save(emu->sb);
    }
    if (!emu || !emu->save_path) {
        return false;
    }
    // mGBA writes the battery save to disk a moment after the game stops
    // changing it. To have it on disk now, write the core's current copy
    // over the start of the file. Anything after it (such as a clock
    // record) is left as it is, and mGBA's own later write is identical.
    void *data = NULL;
    size_t size = emu->core->savedataClone(emu->core, &data);
    if (!size || !data) {
        free(data);
        return false;
    }
    int fd = open(emu->save_path, O_WRONLY | O_CREAT, 0666);
    bool ok = false;
    if (fd >= 0) {
        ok = pwrite(fd, data, size, 0) == (ssize_t) size && fsync(fd) == 0;
        close(fd);
    }
    free(data);
    return ok;
}

EmuPlatform emu_platform(const EmuCore *emu) {
    if (emu->sb) return EmuPlatformGB;
    switch (emu->core->platform(emu->core)) {
    case mPLATFORM_GBA: return EmuPlatformGBA;
    case mPLATFORM_GB:  return EmuPlatformGB;
    default:            return EmuPlatformUnknown;
    }
}

void emu_game_title(const EmuCore *emu, char *out, size_t out_len) {
    if (emu->sb) { sb_game_title(emu->sb, out, out_len); return; }
    char title[17] = { 0 }; // cores copy up to 16 bytes, not NUL-terminated
    emu->core->getGameTitle(emu->core, title);
    snprintf(out, out_len, "%s", title);
}

void emu_video_size(const EmuCore *emu, unsigned *width, unsigned *height) {
    if (emu->sb) { sb_video_size(emu->sb, width, height); return; }
    *width = emu->width;
    *height = emu->height;
}

const uint32_t *emu_framebuffer(const EmuCore *emu) {
    if (emu->sb) return sb_framebuffer(emu->sb);
    return (const uint32_t *) emu->video;
}

size_t emu_video_stride(const EmuCore *emu) {
    if (emu->sb) return sb_video_stride(emu->sb);
    return MAX_WIDTH;
}

double emu_frames_per_second(const EmuCore *emu) {
    if (emu->sb) return sb_frames_per_second(emu->sb);
    return (double) emu->core->frequency(emu->core) / (double) emu->core->frameCycles(emu->core);
}

void emu_set_keys(EmuCore *emu, uint32_t keys) {
    if (emu->sb) { sb_set_keys(emu->sb, keys); return; }
    emu->core->setKeys(emu->core, keys);
}

void emu_run_frame(EmuCore *emu) {
    if (emu->sb) { sb_run_frame(emu->sb); return; }
    emu->core->runFrame(emu->core);
    // Game Boy games can switch to a Super Game Boy border mid-game.
    emu->core->desiredVideoDimensions(emu->core, &emu->width, &emu->height);
}

void emu_set_dmg_palette(EmuCore *emu, const uint32_t *colors) {
    if (!emu) {
        return;
    }
    if (emu->sb) { sb_set_dmg_palette(emu->sb, colors); return; }
    if (emu->core->platform(emu->core) != mPLATFORM_GB) {
        return;
    }
    // mGBA's own default: white, light grey, dark grey, black.
    static const uint32_t grey[4] = { 0xFFFFFF, 0xADADAD, 0x525252, 0x000000 };
    const uint32_t *use = colors ? colors : grey;
    // The same four colours for the background and both sprite palettes.
    char key[16];
    for (int i = 0; i < 12; i++) {
        snprintf(key, sizeof(key), "gb.pal[%d]", i);
        mCoreConfigSetIntValue(&emu->core->config, key, (int) use[i % 4]);
    }
    emu->core->reloadConfigOption(emu->core, "gb.pal", NULL);
    // A game's colours are worked out when it writes its palette registers, so
    // write them again with their current values: a paused game changes now too.
    struct GB *gb = emu->core->board;
    if (gb->model < GB_MODEL_CGB && !(gb->model & GB_MODEL_SGB)) {
        GBVideoWritePalette(&gb->video, GB_REG_BGP, gb->memory.io[GB_REG_BGP]);
        GBVideoWritePalette(&gb->video, GB_REG_OBP0, gb->memory.io[GB_REG_OBP0]);
        GBVideoWritePalette(&gb->video, GB_REG_OBP1, gb->memory.io[GB_REG_OBP1]);
    }
}

void emu_set_speed(EmuCore *emu, unsigned multiplier) {
    if (emu->sb) { sb_set_speed(emu->sb, multiplier); return; }
    // Running N frames per real frame makes N times the audio. Resample to
    // 1/N of the output rate so the sound stays continuous (and pitched up)
    // instead of overflowing the buffer and being dropped.
    if (multiplier < 1) {
        multiplier = 1;
    }
    double rate = emu->sample_rate / multiplier;
    blip_set_rates(emu->core->getAudioChannel(emu->core, 0), emu->core->frequency(emu->core), rate);
    blip_set_rates(emu->core->getAudioChannel(emu->core, 1), emu->core->frequency(emu->core), rate);
}

void emu_reset(EmuCore *emu) {
    if (emu->sb) { sb_reset(emu->sb); return; }
    emu->core->reset(emu->core);
}

size_t emu_read_audio(EmuCore *emu, int16_t *out, size_t max_frames) {
    if (emu->sb) return sb_read_audio(emu->sb, out, max_frames);
    struct blip_t *left = emu->core->getAudioChannel(emu->core, 0);
    struct blip_t *right = emu->core->getAudioChannel(emu->core, 1);
    int available = blip_samples_avail(left);
    if (available > (int) max_frames) {
        available = (int) max_frames;
    }
    if (available <= 0) {
        return 0;
    }
    blip_read_samples(left, out, available, 1);
    blip_read_samples(right, out + 1, available, 1);
    return (size_t) available;
}

bool emu_save_state(EmuCore *emu, const char *path) {
    if (emu->sb) return sb_save_state(emu->sb, path);
    // Written to a temporary file and renamed over the slot, so a crash or
    // the app being closed mid-write never leaves a half-written state.
    size_t len = strlen(path) + 8;
    char *temp = malloc(len);
    if (!temp) {
        return false;
    }
    snprintf(temp, len, "%s.write", path);
    bool ok = false;
    struct VFile *vf = VFileOpen(temp, O_CREAT | O_TRUNC | O_RDWR);
    if (vf) {
        ok = mCoreSaveStateNamed(emu->core, vf, SAVESTATE_SAVEDATA | SAVESTATE_RTC | SAVESTATE_METADATA);
        ok = ok && vf->sync(vf, NULL, 0);
        vf->close(vf);
        ok = ok && rename(temp, path) == 0;
        if (!ok) {
            unlink(temp);
        }
    }
    free(temp);
    return ok;
}

bool emu_load_state(EmuCore *emu, const char *path) {
    if (emu->sb) return sb_load_state(emu->sb, path);
    struct VFile *vf = VFileOpen(path, O_RDONLY);
    if (!vf) {
        return false;
    }
    bool ok = mCoreLoadStateNamed(emu->core, vf, SAVESTATE_RTC);
    vf->close(vf);
    return ok;
}
