// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// EmuCore implementation on top of mGBA (MPL 2.0, https://mgba.io).
// mGBA writes battery saves itself through the VFile we hand it, and the
// GBA core uses its built-in high-level BIOS, so no BIOS file is needed.

#include "EmuCore.h"
#include "EmuLink.h"
#include "EmuCoreSameBoy.h"
#include <bsnes/EmuCoreSNES.h>
#include <melonds/EmuCoreNDS.h>
#include <azahar/EmuCore3DS.h>
#include <ctype.h>
#include <sys/stat.h>

#include <fcntl.h>
#include <stdio.h>
#include <unistd.h>
#include <stdlib.h>
#include <string.h>

#include <mgba/core/core.h>
#include <mgba/core/cheats.h>
#include <mgba/core/serialize.h>
#include <mgba/core/version.h>
#include <mgba-util/vfs.h>
#include <mgba/core/log.h>
#include <mgba/internal/gba/gba.h>
#include <mgba/internal/gb/gb.h>
#include <stdarg.h>

/* mGBA prints every BIOS call, DMA and register write by default: thousands of lines a
 * second while a game starts, enough to stall the first second of play. Only errors are kept. */
static void quiet_log(struct mLogger *logger, int category, enum mLogLevel level, const char *format, va_list args) {
    (void)logger;
    if (!(level & (mLOG_FATAL | mLOG_ERROR))) return;
    fprintf(stderr, "[mGBA] %s: ", mLogCategoryName(category));
    vfprintf(stderr, format, args);
    fputc('\n', stderr);
}
static struct mLogger quiet_logger = { .log = quiet_log, .filter = NULL };

// Audio resampling is our own code (BandlimitedSynth.c), not mGBA's blip_buf.
struct blip_t;
void blip_set_rates(struct blip_t *, double clock_rate, double sample_rate);
int blip_samples_avail(const struct blip_t *);
int blip_read_samples(struct blip_t *, short out[], int count, int stereo);

// Big enough for either system: GBA is 240x160, GB/GBC (with SGB border) up to 256x224.
#define MAX_WIDTH  256
#define MAX_HEIGHT 224
#define AUDIO_BUFFER_SAMPLES 2048

// mGBA and SameBoy only know the first ten keys.
#define HANDHELD_KEYS 0x3FF

struct EmuCore {
    SNESCore *snes;    // set when bsnes runs the game (SNES); every call goes there
    NDSCore *nds;      // set when melonDS runs the game (DS); every call goes there
    N3DSCore *n3ds;    // set when Azahar runs the game (3DS); every call goes there
    SBCore *sb;        // set when SameBoy runs the game; every call goes there
    struct mCore *core;
    color_t *video;
    unsigned width;
    unsigned height;
    double sample_rate;
    char *save_path;   // battery save file, for emu_flush_save
    // mGBA's tilt, gyro and rumble hooks (cartridge hardware), fed by emu_set_motion.
    struct mRotationSource rotation;
    struct mRumble rumble;
    int32_t tilt_x, tilt_y, gyro_z;
    int rumble_on;          // the motor's state
    unsigned rumble_hits;   // times it was switched on since emu_take_rumble
};

// MARK: Cartridge hardware (mGBA)

#define EMU_OF(field, pointer) ((EmuCore *) ((char *) (pointer) - offsetof(EmuCore, field)))
static int32_t read_tilt_x(struct mRotationSource *source) { return EMU_OF(rotation, source)->tilt_x; }
static int32_t read_tilt_y(struct mRotationSource *source) { return EMU_OF(rotation, source)->tilt_y; }
static int32_t read_gyro_z(struct mRotationSource *source) { return EMU_OF(rotation, source)->gyro_z; }
static void set_rumble(struct mRumble *rumble, int enable) {
    EmuCore *emu = EMU_OF(rumble, rumble);
    if (enable && !emu->rumble_on) emu->rumble_hits++;
    emu->rumble_on = enable;
}

static void set_error(char *error, size_t len, const char *message) {
    if (error && len > 0) {
        snprintf(error, len, "%s", message);
    }
}

static bool has_extension(const char *path, const char *extension) {
    const char *dot = strrchr(path, '.');
    if (!dot) return false;
    for (const char *a = dot + 1, *b = extension; ; a++, b++) {
        if (tolower((unsigned char) *a) != *b) return false;
        if (!*a) return true;
    }
}

/// A SNES game: a cartridge header at $7FC0 (LoROM), $FFC0 (HiROM) or
/// $40FFC0 (ExHiROM), after any 512-byte copier header, whose checksum and
/// its complement add up to $FFFF. Homebrew often leaves the checksum unset,
/// so a .sfc/.smc file whose header has a valid map mode also counts.
static bool is_snes(const char *path) {
    struct stat info;
    if (stat(path, &info) != 0 || info.st_size < 0x8000) return false;
    long skip = (info.st_size & 0x7FFF) == 512 ? 512 : 0;
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    bool named = has_extension(path, "sfc") || has_extension(path, "smc");
    bool found = false;
    const long bases[] = { 0x7FC0, 0xFFC0, 0x40FFC0 };
    for (int i = 0; i < 3 && !found; i++) {
        unsigned char header[32];
        if (bases[i] + skip + 32 > info.st_size) break;
        if (fseek(file, bases[i] + skip, SEEK_SET) != 0 || fread(header, 1, 32, file) != 32) break;
        unsigned complement = header[0x1C] | header[0x1D] << 8;
        unsigned checksum = header[0x1E] | header[0x1F] << 8;
        bool mapMode = (header[0x15] & 0xE0) == 0x20;
        found = mapMode && ((complement ^ checksum) == 0xFFFF || named);
    }
    fclose(file);
    return found;
}

/// The CRC-16 the DS header uses (polynomial 0xA001, starting at 0xFFFF).
static unsigned crc16(const unsigned char *data, size_t length) {
    unsigned crc = 0xFFFF;
    for (size_t i = 0; i < length; i++) {
        crc ^= data[i];
        for (int bit = 0; bit < 8; bit++) crc = (crc & 1) ? (crc >> 1) ^ 0xA001 : crc >> 1;
    }
    return crc;
}

/// A DS game: a 512-byte header whose own checksum (at 0x15E, over the first
/// 0x15E bytes) is right, and whose boot-logo checksum (at 0x15C) has the value
/// every DS cartridge carries. A .nds file whose header checksum is right counts too.
static bool is_nds(const char *path) {
    struct stat info;
    if (stat(path, &info) != 0 || info.st_size < 0x200) return false;
    FILE *file = fopen(path, "rb");
    if (!file) return false;
    unsigned char header[0x160];
    bool ok = fread(header, 1, sizeof(header), file) == sizeof(header);
    fclose(file);
    if (!ok) return false;
    unsigned headerCRC = header[0x15E] | header[0x15F] << 8;
    unsigned logoCRC = header[0x15C] | header[0x15D] << 8;
    if (crc16(header, 0x15E) != headerCRC) return false;
    return logoCRC == 0xCF56 || has_extension(path, "nds");
}

static char *ds_firmware_path = NULL;
static uint32_t ds_dns_server = 0;
static bool ds_wifi = false;
static bool ds_rumble_pak = true;

void emu_set_ds_rumble_pak(bool plugged) { ds_rumble_pak = plugged; }

void emu_set_ds_options(const char *firmware_path, uint32_t dns_server, bool wifi) {
    free(ds_firmware_path);
    ds_firmware_path = firmware_path ? strdup(firmware_path) : NULL;
    ds_dns_server = dns_server;
    ds_wifi = wifi;
}

bool emu_ds_prepare_firmware(const char *firmware_path) { return nds_prepare_firmware(firmware_path); }
bool emu_ds_reset_online_settings(const char *firmware_path) { return nds_reset_online_settings(firmware_path); }

static char *n3ds_user_dir = NULL;

void emu_set_3ds_options(const char *user_dir) {
    free(n3ds_user_dir);
    n3ds_user_dir = user_dir ? strdup(user_dir) : NULL;
}

void emu_set_3ds_resolution(unsigned factor) { n3ds_set_resolution(factor); }

bool emu_3ds_self_test_saves(const char *user_dir, char *report, size_t report_len) {
    return n3ds_self_test_saves(user_dir, report, report_len);
}

void emu_touch(EmuCore *emu, int x, int y) {
    if (emu->nds) nds_touch(emu->nds, x, y);
    if (emu->n3ds) n3ds_touch(emu->n3ds, x, y);
}
void emu_release_touch(EmuCore *emu) {
    if (emu->nds) nds_release_touch(emu->nds);
    if (emu->n3ds) n3ds_release_touch(emu->n3ds);
}
void emu_set_analog(EmuCore *emu, float x, float y) { if (emu->n3ds) n3ds_set_circle_pad(emu->n3ds, x, y); }

/// A 3DS program (cartridge image, installable title, executable or homebrew),
/// as Azahar identifies it from the file's contents.
static bool is_3ds(const char *path) {
    static const char *extensions[] = { "3ds", "cci", "cxi", "cia", "3dsx" };
    bool named = false;
    for (size_t i = 0; i < sizeof(extensions) / sizeof(extensions[0]); i++) named |= has_extension(path, extensions[i]);
    return named && n3ds_is_game(path);
}

EmuPlatform emu_detect_platform(const char *rom_path) {
    if (is_nds(rom_path)) {
        return EmuPlatformNDS;
    }
    if (is_3ds(rom_path)) {
        return EmuPlatform3DS;
    }
    struct VFile *vf = VFileOpen(rom_path, O_RDONLY);
    if (!vf) {
        return EmuPlatformUnknown;
    }
    enum mPlatform platform = mCoreIsCompatible(vf);
    vf->close(vf);
    switch (platform) {
    case mPLATFORM_GBA: return EmuPlatformGBA;
    case mPLATFORM_GB:  return EmuPlatformGB;
    default:            return is_snes(rom_path) ? EmuPlatformSNES : EmuPlatformUnknown;
    }
}

const char *emu_core_name(EmuCoreKind kind) {
    switch (kind) {
    case EmuCoreSameBoy: return "SameBoy";
    case EmuCoreBSNES: return "bsnes";
    case EmuCoreMelonDS: return "melonDS";
    case EmuCoreAzahar: return "Azahar";
    default: return "mGBA";
    }
}

const char *emu_core_version(EmuCoreKind kind) {
    switch (kind) {
    case EmuCoreSameBoy: return sb_version();
    case EmuCoreBSNES: return snes_version();
    case EmuCoreMelonDS: return nds_version();
    case EmuCoreAzahar: return n3ds_version();
    default: return projectVersion;
    }
}

EmuCoreKind emu_core_kind(const EmuCore *emu) {
    if (emu->snes) return EmuCoreBSNES;
    if (emu->nds) return EmuCoreMelonDS;
    if (emu->n3ds) return EmuCoreAzahar;
    return emu->sb ? EmuCoreSameBoy : EmuCoreMGBA;
}

EmuCore *emu_create_with_core(EmuCoreKind kind,
                              const char *rom_path, const char *save_path,
                              const char *boot_rom_dir,
                              unsigned audio_sample_rate,
                              char *error, size_t error_len) {
    EmuPlatform platform = emu_detect_platform(rom_path);
    if (platform == EmuPlatform3DS) {
        if (!n3ds_user_dir) {
            set_error(error, error_len, "No folder set for 3DS data.");
            return NULL;
        }
        N3DSCore *n3ds = n3ds_create(rom_path, save_path, n3ds_user_dir, audio_sample_rate, error, error_len);
        if (!n3ds) {
            return NULL;
        }
        EmuCore *emu = calloc(1, sizeof(EmuCore));
        if (!emu) {
            n3ds_destroy(n3ds);
            set_error(error, error_len, "Out of memory.");
            return NULL;
        }
        emu->n3ds = n3ds;
        return emu;
    }
    if (platform == EmuPlatformNDS) {
        NDSOptions options = { ds_firmware_path, ds_dns_server, ds_wifi, ds_rumble_pak };
        NDSCore *nds = nds_create(rom_path, save_path, &options, audio_sample_rate, error, error_len);
        if (!nds) {
            return NULL;
        }
        EmuCore *emu = calloc(1, sizeof(EmuCore));
        if (!emu) {
            nds_destroy(nds);
            set_error(error, error_len, "Out of memory.");
            return NULL;
        }
        emu->nds = nds;
        return emu;
    }
    if (platform == EmuPlatformSNES) {
        SNESCore *snes = snes_create(rom_path, save_path, audio_sample_rate, error, error_len);
        if (!snes) {
            return NULL;
        }
        EmuCore *emu = calloc(1, sizeof(EmuCore));
        if (!emu) {
            snes_destroy(snes);
            set_error(error, error_len, "Out of memory.");
            return NULL;
        }
        emu->snes = snes;
        return emu;
    }
    if (kind == EmuCoreSameBoy && platform == EmuPlatformGB) {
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
    EmuPlatform detected = emu_detect_platform(rom_path);
    if (detected == EmuPlatform3DS) {
        return emu_create_with_core(EmuCoreAzahar, rom_path, save_path, NULL, audio_sample_rate, error, error_len);
    }
    if (detected == EmuPlatformNDS) {
        return emu_create_with_core(EmuCoreMelonDS, rom_path, save_path, NULL, audio_sample_rate, error, error_len);
    }
    if (detected == EmuPlatformSNES) {
        return emu_create_with_core(EmuCoreBSNES, rom_path, save_path, NULL, audio_sample_rate, error, error_len);
    }
    struct VFile *rom = VFileOpen(rom_path, O_RDONLY);
    if (!rom) {
        set_error(error, error_len, "Could not open the game file.");
        return NULL;
    }

    mLogSetDefaultLogger(&quiet_logger);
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
    mCoreLoadConfig(core);

    emu->rotation.readTiltX = read_tilt_x;
    emu->rotation.readTiltY = read_tilt_y;
    emu->rotation.readGyroZ = read_gyro_z;
    emu->rumble.setRumble = set_rumble;
    core->setPeripheral(core, mPERIPH_ROTATION, &emu->rotation);
    core->setPeripheral(core, mPERIPH_RUMBLE, &emu->rumble);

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
    if (emu->snes) {
        snes_destroy(emu->snes);
        free(emu);
        return;
    }
    if (emu->nds) {
        nds_destroy(emu->nds);
        free(emu);
        return;
    }
    if (emu->n3ds) {
        n3ds_destroy(emu->n3ds);
        free(emu);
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
    if (emu && emu->snes) {
        return snes_flush_save(emu->snes);
    }
    if (emu && emu->nds) {
        return nds_flush_save(emu->nds);
    }
    if (emu && emu->n3ds) {
        return n3ds_flush_save(emu->n3ds);
    }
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
    if (emu->snes) return EmuPlatformSNES;
    if (emu->nds) return EmuPlatformNDS;
    if (emu->n3ds) return EmuPlatform3DS;
    if (emu->sb) return EmuPlatformGB;
    switch (emu->core->platform(emu->core)) {
    case mPLATFORM_GBA: return EmuPlatformGBA;
    case mPLATFORM_GB:  return EmuPlatformGB;
    default:            return EmuPlatformUnknown;
    }
}

void emu_game_title(const EmuCore *emu, char *out, size_t out_len) {
    if (emu->snes) { snes_game_title(emu->snes, out, out_len); return; }
    if (emu->nds) { nds_game_title(emu->nds, out, out_len); return; }
    if (emu->n3ds) { n3ds_game_title(emu->n3ds, out, out_len); return; }
    if (emu->sb) { sb_game_title(emu->sb, out, out_len); return; }
    char title[17] = { 0 }; // cores copy up to 16 bytes, not NUL-terminated
    emu->core->getGameTitle(emu->core, title);
    snprintf(out, out_len, "%s", title);
}

void emu_video_size(const EmuCore *emu, unsigned *width, unsigned *height) {
    if (emu->snes) { snes_video_size(emu->snes, width, height); return; }
    if (emu->nds) { *width = NDSScreenWidth; *height = 2 * NDSScreenHeight; return; }
    if (emu->n3ds) { n3ds_video_size(emu->n3ds, width, height); return; }
    if (emu->sb) { sb_video_size(emu->sb, width, height); return; }
    *width = emu->width;
    *height = emu->height;
}

const uint32_t *emu_framebuffer(const EmuCore *emu) {
    if (emu->snes) return snes_framebuffer(emu->snes);
    if (emu->nds) return nds_framebuffer(emu->nds);
    if (emu->n3ds) return n3ds_framebuffer(emu->n3ds);
    if (emu->sb) return sb_framebuffer(emu->sb);
    return (const uint32_t *) emu->video;
}

size_t emu_video_stride(const EmuCore *emu) {
    if (emu->snes) return snes_video_stride(emu->snes);
    if (emu->nds) return NDSScreenWidth;
    if (emu->n3ds) { unsigned w = 0, h = 0; n3ds_video_size(emu->n3ds, &w, &h); return w; }
    if (emu->sb) return sb_video_stride(emu->sb);
    return MAX_WIDTH;
}

double emu_frames_per_second(const EmuCore *emu) {
    if (emu->snes) return snes_frames_per_second(emu->snes);
    if (emu->nds) return nds_frames_per_second(emu->nds);
    if (emu->n3ds) return n3ds_frames_per_second(emu->n3ds);
    if (emu->sb) return sb_frames_per_second(emu->sb);
    return (double) emu->core->frequency(emu->core) / (double) emu->core->frameCycles(emu->core);
}

/// The mGBA core, or NULL when another emulator runs the game (for EmuLink.c).
struct mCore *emu_mgba_core(EmuCore *emu) {
    if (!emu || emu->snes || emu->nds || emu->n3ds || emu->sb) return NULL;
    return emu->core;
}

bool emu_read_memory(EmuCore *emu, uint32_t address, uint8_t *out, size_t length) {
    struct mCore *core = emu_mgba_core(emu);
    if (!core || !out) return false;
    for (size_t i = 0; i < length; i++) out[i] = (uint8_t) core->busRead8(core, address + (uint32_t) i);
    return true;
}

void emu_set_keys(EmuCore *emu, uint32_t keys) {
    if (emu->snes) { snes_set_keys(emu->snes, keys); return; }
    if (emu->nds) { nds_set_keys(emu->nds, keys); return; }
    if (emu->n3ds) { n3ds_set_keys(emu->n3ds, keys); return; }
    keys &= HANDHELD_KEYS;
    if (emu->sb) { sb_set_keys(emu->sb, keys); return; }
    emu->core->setKeys(emu->core, keys);
}

void emu_run_frame(EmuCore *emu) {
    if (emu->snes) { snes_run_frame(emu->snes); return; }
    if (emu->nds) { nds_run_frame(emu->nds); return; }
    if (emu->n3ds) { n3ds_run_frame(emu->n3ds); return; }
    if (emu->sb) { sb_run_frame(emu->sb); return; }
    emu->core->runFrame(emu->core);
    // Game Boy games can switch to a Super Game Boy border mid-game.
    emu->core->desiredVideoDimensions(emu->core, &emu->width, &emu->height);
}

void emu_set_speed(EmuCore *emu, unsigned multiplier) {
    if (emu->snes) { snes_set_speed(emu->snes, multiplier); return; }
    if (emu->nds) { nds_set_speed(emu->nds, multiplier); return; }
    if (emu->n3ds) { n3ds_set_speed(emu->n3ds, multiplier); return; }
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
    if (emu->snes) { snes_reset(emu->snes); return; }
    if (emu->nds) { nds_reset(emu->nds); return; }
    if (emu->n3ds) { n3ds_reset(emu->n3ds); return; }
    if (emu->sb) { sb_reset(emu->sb); return; }
    emu->core->reset(emu->core);
}

size_t emu_read_audio(EmuCore *emu, int16_t *out, size_t max_frames) {
    if (emu->snes) return snes_read_audio(emu->snes, out, max_frames);
    if (emu->nds) return nds_read_audio(emu->nds, out, max_frames);
    if (emu->n3ds) return n3ds_read_audio(emu->n3ds, out, max_frames);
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
    if (emu->snes) return snes_save_state(emu->snes, path);
    if (emu->nds) return nds_save_state(emu->nds, path);
    if (emu->n3ds) return n3ds_save_state(emu->n3ds, path);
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

uint8_t *emu_save_state_to_memory(EmuCore *emu, size_t *size) {
    *size = 0;
    if (emu->snes) return snes_save_state_to_memory(emu->snes, size);
    if (emu->nds) return nds_save_state_to_memory(emu->nds, size);
    if (emu->n3ds) return NULL;
    if (emu->sb) return sb_save_state_to_memory(emu->sb, size);
    struct VFile *vf = VFileMemChunk(NULL, 0);
    if (!vf) return NULL;
    uint8_t *data = NULL;
    // No battery save, screenshot or metadata: only what rewind needs.
    if (mCoreSaveStateNamed(emu->core, vf, 0)) {
        ssize_t length = vf->size(vf);
        data = length > 0 ? malloc((size_t) length) : NULL;
        if (data) {
            vf->seek(vf, 0, SEEK_SET);
            if (vf->read(vf, data, (size_t) length) == length) {
                *size = (size_t) length;
            } else {
                free(data);
                data = NULL;
            }
        }
    }
    vf->close(vf);
    return data;
}

bool emu_load_state_from_memory(EmuCore *emu, const uint8_t *data, size_t size) {
    if (!data || !size) return false;
    if (emu->snes) return snes_load_state_from_memory(emu->snes, data, size);
    if (emu->nds) return nds_load_state_from_memory(emu->nds, data, size);
    if (emu->n3ds) return false;
    if (emu->sb) return sb_load_state_from_memory(emu->sb, data, size);
    struct VFile *vf = VFileFromConstMemory(data, size);
    if (!vf) return false;
    bool ok = mCoreLoadStateNamed(emu->core, vf, 0);
    vf->close(vf);
    return ok;
}

void emu_set_cheats(EmuCore *emu, const char *const *cheats, size_t count, bool *accepted) {
    if (accepted) for (size_t i = 0; i < count; i++) accepted[i] = false;
    if (emu->snes) { snes_set_cheats(emu->snes, cheats, count, accepted); return; }
    if (emu->nds) { nds_set_cheats(emu->nds, cheats, count, accepted); return; }
    if (emu->n3ds) return;
    if (emu->sb) { sb_set_cheats(emu->sb, cheats, count, accepted); return; }
    struct mCheatDevice *device = emu->core->cheatDevice(emu->core);
    if (!device) return;
    // Each set is switched off and refreshed first: that's what undoes its
    // ROM patches (Game Genie), which removing alone leaves in place.
    while (mCheatSetsSize(&device->cheats)) {
        struct mCheatSet *old = *mCheatSetsGetPointer(&device->cheats, 0);
        old->enabled = false;
        mCheatRefresh(device, old);
        mCheatRemoveSet(device, old);
        mCheatSetDeinit(old);
    }
    for (size_t i = 0; i < count; i++) {
        struct mCheatSet *set = device->createSet(device, NULL);
        if (!set) continue;
        bool ok = true, any = false;
        char *copy = strdup(cheats[i] ? cheats[i] : "");
        char *rest = copy;
        for (char *line = strsep(&rest, "\n"); line; line = strsep(&rest, "\n")) {
            while (*line == ' ' || *line == '\t' || *line == '\r') line++;
            size_t length = strlen(line);
            while (length && (line[length - 1] == ' ' || line[length - 1] == '\r' || line[length - 1] == '\t')) line[--length] = 0;
            if (!length) continue;
            any = true;
            // Type 0: mGBA works out which device the code is for.
            ok = set->addLine(set, line, 0) && ok;
        }
        free(copy);
        if (ok && any) {
            mCheatAddSet(device, set);
            // Patch now rather than at the end of the next frame.
            mCheatRefresh(device, set);
            if (accepted) accepted[i] = true;
        } else {
            mCheatSetDeinit(set);
        }
    }
}

bool emu_load_state(EmuCore *emu, const char *path) {
    if (emu->snes) return snes_load_state(emu->snes, path);
    if (emu->nds) return nds_load_state(emu->nds, path);
    if (emu->n3ds) return n3ds_load_state(emu->n3ds, path);
    if (emu->sb) return sb_load_state(emu->sb, path);
    struct VFile *vf = VFileOpen(path, O_RDONLY);
    if (!vf) {
        return false;
    }
    bool ok = mCoreLoadStateNamed(emu->core, vf, SAVESTATE_RTC);
    vf->close(vf);
    return ok;
}

// MARK: Cartridge hardware

uint32_t emu_sensors(const EmuCore *emu) {
    if (emu->snes || emu->n3ds) return 0;
    if (emu->nds) return EmuSensorMic | (ds_rumble_pak ? EmuSensorRumble : 0);
    if (emu->sb) return sb_sensors(emu->sb);
    uint32_t sensors = 0;
    if (emu->core->platform(emu->core) == mPLATFORM_GBA) {
        const struct GBA *gba = emu->core->board;
        uint32_t devices = gba->memory.hw.devices;
        if (devices & HW_TILT) sensors |= EmuSensorTilt;
        if (devices & HW_GYRO) sensors |= EmuSensorGyro;
        if (devices & HW_RUMBLE) sensors |= EmuSensorRumble;
    } else {
        const struct GB *gb = emu->core->board;
        if (gb->memory.mbcType == GB_MBC7) sensors |= EmuSensorTilt;
        if (gb->memory.mbcType == GB_MBC5_RUMBLE) sensors |= EmuSensorRumble;
    }
    return sensors;
}

static int32_t clamp_sensor(double value) {
    return value > 2.0e9 ? 2000000000 : value < -2.0e9 ? -2000000000 : (int32_t) value;
}

void emu_set_motion(EmuCore *emu, float x, float y, float turn) {
    if (emu->sb) { sb_set_motion(emu->sb, x, y); return; }
    if (!emu->core) return;
    // mGBA's scale (as its own front ends use it): about 450 sensor steps per g
    // on the GBA's tilt sensor; the Game Boy's MBC7 reads in finer steps, so
    // about 112 steps per g there, as on the real cartridge.
    double perG = emu->core->platform(emu->core) == mPLATFORM_GBA ? 1.9e9 : 2.35e8;
    emu->tilt_x = clamp_sensor(x * perG);
    emu->tilt_y = clamp_sensor(-y * perG);
    emu->gyro_z = clamp_sensor(-turn * 5.5e8);
}

float emu_take_rumble(EmuCore *emu) {
    if (emu->nds) return nds_take_rumble(emu->nds) ? 1 : 0;
    if (emu->sb) return sb_take_rumble(emu->sb);
    if (!emu->core) return 0;
    float level = (emu->rumble_on || emu->rumble_hits) ? 1 : 0;
    emu->rumble_hits = 0;
    return level;
}

void emu_feed_mic(EmuCore *emu, const int16_t *samples, size_t count) {
    if (emu->nds) nds_mic_feed(emu->nds, samples, count);
}

void emu_set_mic_blow(EmuCore *emu, bool blowing) {
    if (emu->nds) nds_mic_blow(emu->nds, blowing);
}
