// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// PocketPlay's frontend for melonDS: the Platform functions melonDS asks its
// host for (files, threads, saves, Wi-Fi packets), and the C API in
// EmuCoreNDS.h. melonDS itself is used unmodified.

#include "EmuCoreNDS.h"

#include <algorithm>
#include <atomic>
#include <cctype>
#include <cstdlib>
#include <chrono>
#include <condition_variable>
#include <cstdarg>
#include <cstdio>
#include <cstring>
#include <ctime>
#include <memory>
#include <mutex>
#include <random>
#include <string>
#include <thread>
#include <vector>

#include <sys/stat.h>
#include <unistd.h>

#include "Args.h"
#include "NDS.h"
#include "NDSCart.h"
#include "GPU3D_Soft.h"
#include "Platform.h"
#include "SPI_Firmware.h"
#include "Savestate.h"
#include "net/Net.h"
#include "net/Net_Slirp.h"
#include "version.h"

using namespace melonDS;

namespace {

constexpr double kFramesPerSecond = 33513982.0 / 560190.0; // 59.8261
constexpr size_t kAudioFrames = 16384;
constexpr int kScreenPixels = NDSScreenWidth * NDSScreenHeight;
constexpr std::u16string_view kOwnerName = u"Player";

std::string errorText;

} // namespace

struct NDSCore {
    std::unique_ptr<NDS> nds;
    std::string romPath;
    std::string savePath;
    std::string firmwarePath;
    std::vector<u8> save;        // the game's save as last written by the game
    bool saveDirty = false;
    std::mutex saveLock;
    bool firmwareDirty = false;
    std::vector<u8> firmware;    // copy of the firmware as the game last wrote it
    std::mutex firmwareLock;
    uint32_t video[kScreenPixels * 2] = {};
    unsigned sampleRate = 48000;
    std::unique_ptr<Net> net;
    std::string title;
    // Microphone sound waiting for the game (a ring), fed and taken on the emulation thread.
    int16_t mic[8192] = {};
    size_t micRead = 0, micCount = 0;
    bool micBlow = false;
    uint32_t noise = 0x12345678;
    unsigned rumbleBuzzes = 0;
};

static NDSCore *active = nullptr;

// MARK: - Firmware

namespace {

bool readFile(const std::string &path, std::vector<u8> &out) {
    FILE *f = fopen(path.c_str(), "rb");
    if (!f) return false;
    fseek(f, 0, SEEK_END);
    long length = ftell(f);
    fseek(f, 0, SEEK_SET);
    if (length <= 0) { fclose(f); return false; }
    out.resize(size_t(length));
    bool ok = fread(out.data(), 1, out.size(), f) == out.size();
    fclose(f);
    return ok;
}

/// Writes beside the file first, then renames, so a crash never leaves half a file.
bool writeFile(const std::string &path, const u8 *data, size_t length) {
    std::string temp = path + ".write";
    FILE *f = fopen(temp.c_str(), "wb");
    if (!f) return false;
    bool ok = fwrite(data, 1, length, f) == length;
    ok = (fclose(f) == 0) && ok;
    if (!ok || rename(temp.c_str(), path.c_str()) != 0) { unlink(temp.c_str()); return false; }
    return true;
}

/// A firmware built by melonDS, with a MAC address of its own (the console's
/// maker's prefix and three random bytes), so two players never share one.
Firmware buildFirmware() {
    Firmware firmware(0);
    auto &header = firmware.GetHeader();
    std::random_device random;
    MacAddress mac = DEFAULT_MAC;
    mac[3] = u8(random()); mac[4] = u8(random()); mac[5] = u8(random());
    header.MacAddr = mac;
    header.UpdateChecksum();
    firmware.UpdateChecksums();
    return firmware;
}

bool loadFirmware(const std::string &path, Firmware &out) {
    std::vector<u8> data;
    if (path.empty() || !readFile(path, data)) return false;
    Firmware firmware(data.data(), u32(data.size()));
    if (!firmware.Buffer() || firmware.GetHeader().Identifier != GENERATED_FIRMWARE_IDENTIFIER) return false;
    out = std::move(firmware);
    return true;
}

/// The owner settings PocketPlay always uses, and the Wi-Fi connection's DNS server.
void customise(Firmware &firmware, uint32_t dns) {
    for (auto &user : firmware.GetUserData()) {
        memset(user.Nickname, 0, sizeof(user.Nickname));
        memcpy(user.Nickname, kOwnerName.data(), kOwnerName.size() * sizeof(char16_t));
        user.NameLength = u16(kOwnerName.size());
        user.Settings = u16((user.Settings & ~Firmware::Language::Reserved) | Firmware::Language::English);
        user.UpdateChecksum();
    }
    // Connection 1 is the access point melonDS emulates. Its address comes from
    // that access point; only the DNS server is set, which is how a game finds
    // the online service it talks to.
    auto &points = firmware.GetAccessPoints();
    Firmware::WifiAccessPoint &point = points[0];
    if (point.Status != Firmware::AccessPointStatus::Normal || strncmp(point.SSID, DEFAULT_SSID, sizeof(point.SSID)) != 0) {
        u8 id[6];
        memcpy(id, point.NintendoWFCID, sizeof(id));
        point = Firmware::WifiAccessPoint(0);
        memcpy(point.NintendoWFCID, id, sizeof(id));
    }
    const u8 bytes[4] = {u8(dns >> 24), u8(dns >> 16), u8(dns >> 8), u8(dns)};
    memcpy(&point.PrimaryDns, bytes, 4);
    memcpy(&point.SecondaryDns, bytes, 4);
    point.UpdateChecksum();
    firmware.UpdateChecksums();
}

} // namespace

// MARK: - Platform (what melonDS asks of its host)

namespace melonDS::Platform {

void SignalStop(StopReason, void *) {}

struct FileHandle { FILE *file; };

std::string GetLocalFilePath(const std::string &filename) { return filename; }

FileHandle *OpenFile(const std::string &path, FileMode mode) {
    const char *how;
    bool exists = access(path.c_str(), F_OK) == 0;
    if ((mode & FileMode::NoCreate) && !exists) return nullptr;
    if ((mode & FileMode::ReadWrite) == FileMode::ReadWrite)
        how = (mode & FileMode::Preserve) && exists ? "r+b" : "w+b";
    else if (mode & FileMode::Write)
        how = (mode & FileMode::Append) ? "ab" : "wb";
    else
        how = "rb";
    FILE *file = fopen(path.c_str(), how);
    return file ? new FileHandle{file} : nullptr;
}

FileHandle *OpenLocalFile(const std::string &path, FileMode mode) { return OpenFile(path, mode); }
bool FileExists(const std::string &name) { return access(name.c_str(), F_OK) == 0; }
bool LocalFileExists(const std::string &name) { return FileExists(name); }
bool CheckFileWritable(const std::string &path) { return access(path.c_str(), W_OK) == 0 || !FileExists(path); }
bool CheckLocalFileWritable(const std::string &path) { return CheckFileWritable(path); }
bool CloseFile(FileHandle *file) { if (!file) return false; bool ok = fclose(file->file) == 0; delete file; return ok; }
bool IsEndOfFile(FileHandle *file) { return feof(file->file) != 0; }
bool FileReadLine(char *str, int count, FileHandle *file) { return fgets(str, count, file->file) != nullptr; }
u64 FilePosition(FileHandle *file) { return u64(ftell(file->file)); }
bool FileSeek(FileHandle *file, s64 offset, FileSeekOrigin origin) {
    int whence = origin == FileSeekOrigin::Start ? SEEK_SET : origin == FileSeekOrigin::Current ? SEEK_CUR : SEEK_END;
    return fseek(file->file, long(offset), whence) == 0;
}
void FileRewind(FileHandle *file) { rewind(file->file); }
u64 FileRead(void *data, u64 size, u64 count, FileHandle *file) { return fread(data, size_t(size), size_t(count), file->file); }
bool FileFlush(FileHandle *file) { return fflush(file->file) == 0; }
u64 FileWrite(const void *data, u64 size, u64 count, FileHandle *file) { return fwrite(data, size_t(size), size_t(count), file->file); }
u64 FileWriteFormatted(FileHandle *file, const char *fmt, ...) {
    va_list args; va_start(args, fmt);
    int written = vfprintf(file->file, fmt, args);
    va_end(args);
    return written < 0 ? 0 : u64(written);
}
u64 FileLength(FileHandle *file) {
    long at = ftell(file->file);
    fseek(file->file, 0, SEEK_END);
    long length = ftell(file->file);
    fseek(file->file, at, SEEK_SET);
    return u64(length);
}

void Log(LogLevel level, const char *fmt, ...) {
#ifdef DEBUG
    if (level < LogLevel::Warn) return;
    va_list args; va_start(args, fmt);
    vfprintf(stderr, fmt, args);
    va_end(args);
#else
    (void)level; (void)fmt;
#endif
}

struct Thread { std::thread thread; };
Thread *Thread_Create(std::function<void()> func) { return new Thread{std::thread(std::move(func))}; }
void Thread_Free(Thread *thread) { if (thread && thread->thread.joinable()) thread->thread.detach(); delete thread; }
void Thread_Wait(Thread *thread) { if (thread && thread->thread.joinable()) thread->thread.join(); }

struct Semaphore { std::mutex lock; std::condition_variable signal; int count = 0; };
Semaphore *Semaphore_Create() { return new Semaphore; }
void Semaphore_Free(Semaphore *sema) { delete sema; }
void Semaphore_Reset(Semaphore *sema) { std::lock_guard<std::mutex> hold(sema->lock); sema->count = 0; }
void Semaphore_Wait(Semaphore *sema) {
    std::unique_lock<std::mutex> hold(sema->lock);
    sema->signal.wait(hold, [&] { return sema->count > 0; });
    sema->count--;
}
bool Semaphore_TryWait(Semaphore *sema, int timeout_ms) {
    std::unique_lock<std::mutex> hold(sema->lock);
    if (!sema->signal.wait_for(hold, std::chrono::milliseconds(timeout_ms), [&] { return sema->count > 0; })) return false;
    sema->count--;
    return true;
}
void Semaphore_Post(Semaphore *sema, int count) {
    { std::lock_guard<std::mutex> hold(sema->lock); sema->count += count; }
    sema->signal.notify_all();
}

struct Mutex { std::mutex lock; };
Mutex *Mutex_Create() { return new Mutex; }
void Mutex_Free(Mutex *mutex) { delete mutex; }
void Mutex_Lock(Mutex *mutex) { mutex->lock.lock(); }
void Mutex_Unlock(Mutex *mutex) { mutex->lock.unlock(); }
bool Mutex_TryLock(Mutex *mutex) { return mutex->lock.try_lock(); }

void Sleep(u64 usecs) { std::this_thread::sleep_for(std::chrono::microseconds(usecs)); }
u64 GetMSCount() {
    return u64(std::chrono::duration_cast<std::chrono::milliseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
}
u64 GetUSCount() {
    return u64(std::chrono::duration_cast<std::chrono::microseconds>(std::chrono::steady_clock::now().time_since_epoch()).count());
}

void WriteNDSSave(const u8 *savedata, u32 savelen, u32, u32, void *userdata) {
    auto *core = static_cast<NDSCore *>(userdata);
    if (!core) return;
    std::lock_guard<std::mutex> hold(core->saveLock);
    core->save.assign(savedata, savedata + savelen);
    core->saveDirty = true;
}
void WriteGBASave(const u8 *, u32, u32, u32, void *) {}

void WriteFirmware(const Firmware &firmware, u32, u32, void *userdata) {
    auto *core = static_cast<NDSCore *>(userdata);
    if (!core || core->firmwarePath.empty()) return;
    std::lock_guard<std::mutex> hold(core->firmwareLock);
    core->firmware.assign(firmware.Buffer(), firmware.Buffer() + firmware.Length());
    core->firmwareDirty = true;
}

void WriteDateTime(int, int, int, int, int, int, void *) {}

// Local wireless play between consoles isn't offered.
void MP_Begin(void *) {}
void MP_End(void *) {}
int MP_SendPacket(u8 *, int, u64, void *) { return 0; }
int MP_RecvPacket(u8 *, u64 *, void *) { return 0; }
int MP_SendCmd(u8 *, int, u64, void *) { return 0; }
int MP_SendReply(u8 *, int, u64, u16, void *) { return 0; }
int MP_SendAck(u8 *, int, u64, void *) { return 0; }
int MP_RecvHostPacket(u8 *, u64 *, void *) { return 0; }
u16 MP_RecvReplies(u8 *, u64, u16, void *) { return 0; }

// Internet: frames from the emulated access point go through libslirp, which
// opens ordinary sockets on the device.
int Net_SendPacket(u8 *data, int len, void *userdata) {
    auto *core = static_cast<NDSCore *>(userdata);
    return core && core->net ? core->net->SendPacket(data, len, 0) : 0;
}
int Net_RecvPacket(u8 *data, void *userdata) {
    auto *core = static_cast<NDSCore *>(userdata);
    return core && core->net ? core->net->RecvPacket(data, 0) : 0;
}

void Camera_Start(int, void *) {}
void Camera_Stop(int, void *) {}
void Camera_CaptureFrame(int, u32 *frame, int width, int height, bool, void *) {
    memset(frame, 0, size_t(width) * size_t(height) * sizeof(u32));
}

void Mic_Start(void *) {}
void Mic_Stop(void *) {}
// Blowing: loud noise. Otherwise whatever the phone's microphone gave, else silence.
int Mic_ReadInput(s16 *data, int maxlength, void *userdata) {
    auto *core = static_cast<NDSCore *>(userdata);
    if (!core || maxlength <= 0) return 0;
    if (core->micBlow) {
        for (int i = 0; i < maxlength; i++) {
            core->noise ^= core->noise << 13; core->noise ^= core->noise >> 17; core->noise ^= core->noise << 5;
            data[i] = s16(int32_t(core->noise & 0xFFFF) - 0x8000) / 2;
        }
        return maxlength;
    }
    if (core->micCount == 0) { memset(data, 0, size_t(maxlength) * sizeof(s16)); return maxlength; }
    constexpr size_t size = sizeof(core->mic) / sizeof(core->mic[0]);
    int n = int(std::min(size_t(maxlength), core->micCount));
    for (int i = 0; i < n; i++) data[i] = core->mic[(core->micRead + size_t(i)) % size];
    core->micRead = (core->micRead + size_t(n)) % size;
    core->micCount -= size_t(n);
    return n;
}

// DSi-only sound decoding; PocketPlay runs the DS.
struct AACDecoder {};
AACDecoder *AAC_Init() { return nullptr; }
void AAC_DeInit(AACDecoder *) {}
bool AAC_Configure(AACDecoder *, int, int) { return false; }
bool AAC_DecodeFrame(AACDecoder *, const void *, int, void *, int) { return false; }

bool Addon_KeyDown(KeyType, void *) { return false; }
void Addon_RumbleStart(u32, void *userdata) {
    if (auto *core = static_cast<NDSCore *>(userdata)) core->rumbleBuzzes++;
}
void Addon_RumbleStop(void *) {}
float Addon_MotionQuery(MotionQueryType type, void *) {
    return type == MotionAccelerationZ ? 9.80665f : 0.0f;
}

// Nothing is ever loaded at run time.
struct DynamicLibrary {};
DynamicLibrary *DynamicLibrary_Load(const char *) { return nullptr; }
void DynamicLibrary_Unload(DynamicLibrary *) {}
void *DynamicLibrary_LoadFunction(DynamicLibrary *, const char *) { return nullptr; }

} // namespace melonDS::Platform

// MARK: - C API

static void fail(char *error, size_t error_len, const char *message) {
    if (error && error_len) snprintf(error, error_len, "%s", message);
}

const char *nds_version(void) { return MELONDS_VERSION_BASE; }

bool nds_prepare_firmware(const char *path) {
    if (!path || !*path) return false;
    Firmware firmware(0);
    if (loadFirmware(path, firmware)) return true;
    Firmware built = buildFirmware();
    return writeFile(path, built.Buffer(), built.Length());
}

bool nds_reset_online_settings(const char *path) {
    if (!path || !*path) return false;
    Firmware firmware(0);
    if (!loadFirmware(path, firmware)) return access(path, F_OK) != 0; // nothing stored: nothing to clear
    firmware.GetAccessPoints() = {Firmware::WifiAccessPoint(0), Firmware::WifiAccessPoint(), Firmware::WifiAccessPoint()};
    firmware.UpdateChecksums();
    return writeFile(path, firmware.Buffer(), firmware.Length());
}

NDSCore *nds_create(const char *rom_path, const char *save_path, const NDSOptions *options,
                    unsigned sample_rate, char *error, size_t error_len) {
    if (active) { fail(error, error_len, "Another DS game is already running."); return nullptr; }
    std::vector<u8> rom;
    if (!rom_path || !readFile(rom_path, rom) || rom.size() < 0x200) {
        fail(error, error_len, "Couldn't read the game file.");
        return nullptr;
    }

    auto core = std::make_unique<NDSCore>();
    core->romPath = rom_path;
    core->savePath = save_path ? save_path : "";
    core->firmwarePath = options && options->firmware_path ? options->firmware_path : "";
    core->sampleRate = sample_rate ? sample_rate : 48000;

    NDSCart::NDSCartArgs cartArgs;
    if (!core->savePath.empty() && readFile(core->savePath, core->save) && !core->save.empty()) {
        cartArgs.SRAM = std::make_unique<u8[]>(core->save.size());
        memcpy(cartArgs.SRAM.get(), core->save.data(), core->save.size());
        cartArgs.SRAMLength = u32(core->save.size());
    }
    auto romData = std::make_unique<u8[]>(rom.size());
    memcpy(romData.get(), rom.data(), rom.size());
    auto cart = NDSCart::ParseROM(std::move(romData), u32(rom.size()), core.get(), std::move(cartArgs));
    if (!cart) { fail(error, error_len, "This isn't a DS game PocketPlay can run."); return nullptr; }
    char title[13] = {};
    memcpy(title, cart->GetHeader().GameTitle, 12);
    core->title = title;
    while (!core->title.empty() && (core->title.back() == ' ' || core->title.back() == '\0')) core->title.pop_back();

    Firmware firmware(0);
    bool loaded = !core->firmwarePath.empty() && loadFirmware(core->firmwarePath, firmware);
    if (!loaded) firmware = buildFirmware();
    std::vector<u8> before(firmware.Buffer(), firmware.Buffer() + firmware.Length());
    customise(firmware, options ? options->dns_server : 0);
    // Kept on disk as the game will see it (so its address stays the same next time).
    bool changed = !loaded || memcmp(before.data(), firmware.Buffer(), before.size()) != 0;
    if (changed && !core->firmwarePath.empty()) writeFile(core->firmwarePath, firmware.Buffer(), firmware.Length());

    NDSArgs args;
    args.Firmware = std::move(firmware);
    args.JIT = std::nullopt;
    args.OutputSampleRate = double(core->sampleRate);
    args.Interpolation = AudioInterpolation::Cubic;
    core->nds = std::make_unique<NDS>(std::move(args), core.get());
    auto &renderer = static_cast<SoftRenderer &>(core->nds->GPU.GetRenderer3D());
    renderer.SetThreaded(true, core->nds->GPU);

    if (options && options->wifi) {
        core->net = std::make_unique<Net>();
        Net *net = core->net.get();
        net->SetDriver(std::make_unique<Net_Slirp>([net](const u8 *data, int len) { net->RXEnqueue(data, len); }));
        net->RegisterInstance(0);
    }

    core->nds->SetNDSCart(std::move(cart));
    if (options && options->rumble_pak) core->nds->SetGBACart(GBACart::LoadAddon(GBAAddon_RumblePak, core.get()));
    core->nds->Reset();
    // There's no console BIOS to boot through, so the game is started directly.
    core->nds->SetupDirectBoot(rom_path);
    time_t now = time(nullptr);
    struct tm local;
    localtime_r(&now, &local);
    core->nds->RTC.SetDateTime(local.tm_year + 1900, local.tm_mon + 1, local.tm_mday,
                               local.tm_hour, local.tm_min, local.tm_sec);
    core->nds->Start();
    active = core.get();
    return core.release();
}

void nds_destroy(NDSCore *core) {
    if (!core) return;
    // The one-game lock is let go whatever happens below: a save that can't be
    // written (its file deleted, the disk full) must never leave the DS "in use".
    if (active == core) active = nullptr;
    try { nds_flush_save(core); } catch (...) {}
    try { core->nds->Stop(); } catch (...) {}
    core->nds.reset();
    core->net.reset();
    delete core;
}

void nds_game_title(const NDSCore *core, char *out, size_t out_len) {
    if (out && out_len) snprintf(out, out_len, "%s", core->title.c_str());
}

const uint32_t *nds_framebuffer(const NDSCore *core) { return core->video; }
double nds_frames_per_second(const NDSCore *) { return kFramesPerSecond; }

void nds_set_keys(NDSCore *core, uint32_t keys) {
    // melonDS takes a mask of released keys.
    core->nds->SetKeyMask(~keys & 0xFFF);
}

void nds_touch(NDSCore *core, int x, int y) {
    x = x < 0 ? 0 : x > 255 ? 255 : x;
    y = y < 0 ? 0 : y > 191 ? 191 : y;
    core->nds->TouchScreen(u16(x), u16(y));
}

void nds_release_touch(NDSCore *core) { core->nds->ReleaseScreen(); }
void nds_set_lid_closed(NDSCore *core, bool closed) { core->nds->SetLidClosed(closed); }

void nds_mic_feed(NDSCore *core, const int16_t *samples, size_t count) {
    constexpr size_t size = sizeof(core->mic) / sizeof(core->mic[0]);
    for (size_t i = 0; i < count; i++) {
        if (core->micCount == size) { core->micRead = (core->micRead + 1) % size; core->micCount--; } // drop the oldest
        core->mic[(core->micRead + core->micCount) % size] = samples[i];
        core->micCount++;
    }
}

void nds_mic_blow(NDSCore *core, bool blowing) { core->micBlow = blowing; }

unsigned nds_take_rumble(NDSCore *core) {
    unsigned buzzes = core->rumbleBuzzes;
    core->rumbleBuzzes = 0;
    return buzzes;
}

void nds_run_frame(NDSCore *core) {
    core->nds->RunFrame();
    // melonDS's pixels are B,G,R,A in memory; PocketPlay's are R,G,B,X.
    int front = core->nds->GPU.FrontBuffer;
    for (int screen = 0; screen < 2; screen++) {
        const u32 *source = core->nds->GPU.Framebuffer[front][screen].get();
        uint32_t *out = core->video + screen * kScreenPixels;
        if (!source) { memset(out, 0, kScreenPixels * sizeof(uint32_t)); continue; }
        for (int i = 0; i < kScreenPixels; i++) {
            u32 p = source[i];
            out[i] = ((p >> 16) & 0xFF) | (p & 0xFF00) | ((p & 0xFF) << 16);
        }
    }
}

void nds_reset(NDSCore *core) {
    nds_flush_save(core);
    core->nds->Reset();
    core->nds->SetupDirectBoot(core->romPath);
    core->nds->Start();
}

void nds_set_speed(NDSCore *core, unsigned multiplier) {
    // N frames per real frame make N times the samples: ask for 1/N of the rate
    // so the stream stays continuous (and pitched up).
    if (multiplier < 1) multiplier = 1;
    core->nds->SPU.SetOutputSampleRate(double(core->sampleRate) / multiplier);
}

size_t nds_read_audio(NDSCore *core, int16_t *out, size_t max_frames) {
    return size_t(core->nds->SPU.ReadOutput(out, int(max_frames)));
}

bool nds_flush_save(NDSCore *core) {
    bool ok = true;
    {
        std::lock_guard<std::mutex> hold(core->saveLock);
        if (core->saveDirty && !core->savePath.empty()) {
            ok = writeFile(core->savePath, core->save.data(), core->save.size());
            if (ok) core->saveDirty = false;
        }
    }
    std::lock_guard<std::mutex> hold(core->firmwareLock);
    if (core->firmwareDirty) {
        // The game wrote its online ID (or settings) to the firmware: keep it.
        if (writeFile(core->firmwarePath, core->firmware.data(), core->firmware.size())) core->firmwareDirty = false;
    }
    return ok;
}

bool nds_save_state(NDSCore *core, const char *path) {
    Savestate state;
    if (state.Error || !core->nds->DoSavestate(&state) || state.Error) return false;
    state.Finish();
    return writeFile(path, static_cast<const u8 *>(state.Buffer()), state.Length());
}

uint8_t *nds_save_state_to_memory(NDSCore *core, size_t *size) {
    *size = 0;
    Savestate state;
    if (state.Error || !core->nds->DoSavestate(&state) || state.Error) return nullptr;
    state.Finish();
    auto data = static_cast<uint8_t *>(malloc(state.Length()));
    if (!data) return nullptr;
    memcpy(data, state.Buffer(), state.Length());
    *size = state.Length();
    return data;
}

bool nds_load_state_from_memory(NDSCore *core, const uint8_t *data, size_t size) {
    Savestate state(const_cast<uint8_t *>(data), u32(size), false);
    if (state.Error) return false;
    return core->nds->DoSavestate(&state) && !state.Error;
}

void nds_set_cheats(NDSCore *core, const char *const *cheats, size_t count, bool *accepted) {
    std::vector<ARCode> codes;
    for (size_t i = 0; i < count; i++) {
        std::vector<u32> words;
        std::string digits;
        bool ok = true;
        for (const char *c = cheats[i] ? cheats[i] : ""; ; c++) {
            if (*c && isxdigit((unsigned char) *c)) { digits += *c; continue; }
            if (!digits.empty()) {
                if (digits.size() != 8) ok = false;
                else words.push_back(u32(strtoul(digits.c_str(), nullptr, 16)));
                digits.clear();
            }
            if (!*c) break;
            if (!isspace((unsigned char) *c) && *c != ':' && *c != '-') ok = false;
        }
        ok = ok && !words.empty() && words.size() % 2 == 0;
        if (accepted) accepted[i] = ok;
        if (!ok) continue;
        ARCode code;
        code.Parent = nullptr;
        code.Name = "Cheat";
        code.Enabled = true;
        code.Code = words;
        codes.push_back(code);
    }
    core->nds->AREngine.Cheats = codes;
}

bool nds_load_state(NDSCore *core, const char *path) {
    std::vector<u8> data;
    if (!path || !readFile(path, data)) return false;
    Savestate state(data.data(), u32(data.size()), false);
    if (state.Error) return false;
    // Keep the console as it was if the state can't be read.
    Savestate backup;
    core->nds->DoSavestate(&backup);
    if (!core->nds->DoSavestate(&state) || state.Error) {
        backup.Finish();
        Savestate restore(backup.Buffer(), backup.Length(), false);
        core->nds->DoSavestate(&restore);
        return false;
    }
    return true;
}
