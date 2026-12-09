// PocketPlay
// Copyright (C) 2026 rzed13
// SPDX-License-Identifier: GPL-3.0-or-later

// Azahar behind EmuCore3DS.h. Azahar's System is a single global object, so
// one game runs at a time. Everything here runs on the caller's (emulation)
// thread.

#import <Foundation/Foundation.h>
#include <TargetConditionals.h>
#import <QuartzCore/CAMetalLayer.h>

#include "EmuCore3DS.h"

#include <algorithm>
#include <array>
#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <fstream>
#include <memory>
#include <mutex>
#include <string>
#include <vector>

#include "audio_core/sink.h"
#include "audio_core/sink_details.h"
#include "common/common_paths.h"
#include "common/file_util.h"
#include "common/logging/backend.h"
#include "common/param_package.h"
#include "common/scm_rev.h"
#include "common/settings.h"
#include "core/core.h"
#include "core/file_sys/archive_extsavedata.h"
#include "core/file_sys/archive_source_sd_savedata.h"
#include "core/file_sys/directory_backend.h"
#include "core/file_sys/file_backend.h"
#include "core/frontend/applets/default_applets.h"
#include "core/frontend/emu_window.h"
#include "core/frontend/framebuffer_layout.h"
#include <mach/mach.h>
#include "core/frontend/image_interface.h"
#include "core/frontend/input.h"
#include "core/hle/service/fs/archive.h"
#include "core/hle/service/service.h"
#include "core/loader/loader.h"
#include "video_core/gpu.h"
#include "video_core/renderer_base.h"
#include "video_core/renderer_vulkan/renderer_vulkan.h"

namespace {

constexpr double kFramesPerSecond = 59.8261;   // 268111856 / 4481136 cycles per frame
constexpr unsigned kNativeRate = AudioCore::native_sample_rate;
constexpr size_t kAudioCapacity = 32768;        // stereo frames

// MARK: Input

/// The pad state, written by the app between frames and read by Azahar's HID service.
struct Pad {
    std::atomic<uint32_t> keys{0};
    std::atomic<float> x{0}, y{0};
};
Pad pad;

class Button final : public Input::ButtonDevice {
public:
    explicit Button(uint32_t mask) : mask(mask) {}
    bool GetStatus() const override { return (pad.keys.load() & mask) != 0; }

private:
    uint32_t mask;
};

class ButtonFactory final : public Input::Factory<Input::ButtonDevice> {
public:
    std::unique_ptr<Input::ButtonDevice> Create(const Common::ParamPackage &params) override {
        return std::make_unique<Button>(uint32_t(params.Get("mask", 0)));
    }
};

class Stick final : public Input::AnalogDevice {
public:
    std::tuple<float, float> GetStatus() const override { return {pad.x.load(), pad.y.load()}; }
};

class StickFactory final : public Input::Factory<Input::AnalogDevice> {
public:
    std::unique_ptr<Input::AnalogDevice> Create(const Common::ParamPackage &) override {
        return std::make_unique<Stick>();
    }
};

/// Azahar's button order (Settings::NativeButton) against PocketPlay's key bits.
uint32_t maskFor(int button) {
    using namespace Settings::NativeButton;
    switch (button) {
    case A: return N3DSKeyA;
    case B: return N3DSKeyB;
    case X: return N3DSKeyX;
    case Y: return N3DSKeyY;
    case Up: return N3DSKeyUp;
    case Down: return N3DSKeyDown;
    case Left: return N3DSKeyLeft;
    case Right: return N3DSKeyRight;
    case L: return N3DSKeyL;
    case R: return N3DSKeyR;
    case Start: return N3DSKeyStart;
    case Select: return N3DSKeySelect;
    default: return 0;   // ZL, ZR, Home, Power, debug buttons: not on the skin
    }
}

// MARK: Audio

/// Receives Azahar's 32728 Hz output and converts it to the app's rate.
struct AudioBuffer {
    std::mutex lock;
    std::vector<int16_t> samples = std::vector<int16_t>(kAudioCapacity * 2);
    size_t head = 0, count = 0;
    unsigned outputRate = 48000;
    unsigned multiplier = 1;
    double phase = 0;
    int16_t last[2] = {0, 0};

    void reset() {
        std::lock_guard<std::mutex> guard(lock);
        head = count = 0;
        phase = 0;
    }

    void put(int16_t l, int16_t r) {
        size_t tail = (head + count) % kAudioCapacity;
        samples[tail * 2] = l;
        samples[tail * 2 + 1] = r;
        if (count < kAudioCapacity) count++;
        else head = (head + 1) % kAudioCapacity;   // full: drop the oldest
    }

    /// Linear resampling: at N times speed, 1/N of the rate, so the output
    /// stays real time while the game runs faster.
    void push(const int16_t *in, size_t frames) {
        std::lock_guard<std::mutex> guard(lock);
        const double step = double(kNativeRate) * multiplier / outputRate;
        for (size_t i = 0; i < frames; i++) {
            const int16_t l = in[i * 2], r = in[i * 2 + 1];
            while (phase < 1.0) {
                put(int16_t(last[0] + (l - last[0]) * phase), int16_t(last[1] + (r - last[1]) * phase));
                phase += step;
            }
            phase -= 1.0;
            last[0] = l;
            last[1] = r;
        }
    }

    size_t read(int16_t *out, size_t max) {
        std::lock_guard<std::mutex> guard(lock);
        size_t n = std::min(max, count);
        for (size_t i = 0; i < n; i++) {
            size_t at = (head + i) % kAudioCapacity;
            out[i * 2] = samples[at * 2];
            out[i * 2 + 1] = samples[at * 2 + 1];
        }
        head = (head + n) % kAudioCapacity;
        count -= n;
        return n;
    }
};
AudioBuffer audio;

class Sink final : public AudioCore::Sink {
public:
    unsigned int GetNativeSampleRate() const override { return kNativeRate; }
    void SetCallback(std::function<void(s16 *, std::size_t)>) override {}
    bool ImmediateSubmission() override { return true; }
    void PushSamples(const void *data, std::size_t frames) override {
        audio.push(static_cast<const int16_t *>(data), frames);
    }
};

// MARK: Window

/// Azahar draws into a Metal layer that's never shown; PocketPlay reads each
/// frame back instead (see `captureFrame`).
class Window final : public Frontend::EmuWindow {
public:
    explicit Window(unsigned scale) {
        layer = [CAMetalLayer layer];
        layer.drawableSize = CGSizeMake(N3DSFrameWidth * scale, N3DSFrameHeight * scale);
        layer.framebufferOnly = NO;
        window_info.type = Frontend::WindowSystemType::MacOS;   // a CAMetalLayer, which iOS also uses
        window_info.render_surface = (__bridge void *)layer;
        window_info.render_surface_scale = 1.0f;
        UpdateCurrentFramebufferLayout(N3DSFrameWidth * scale, N3DSFrameHeight * scale);
    }
    void PollEvents() override {}

    CAMetalLayer *layer;
};

// MARK: Save files

/// A game's save lives in Azahar's emulated SD card as a folder (plus an
/// "extra data" folder some games use). PocketPlay keeps one file per game,
/// so the two folders are packed into it: "PPSAVE3D", then for each file a
/// u32 path length, the path (relative to the SD card's "Nintendo 3DS/<ids>/"
/// folder), a u64 size and the bytes.
constexpr char kSaveMagic[8] = {'P', 'P', 'S', 'A', 'V', 'E', '3', 'D'};

std::string sdRoot() {
    return FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir) + "Nintendo 3DS/" +
           SYSTEM_ID + "/" + SDCARD_ID + "/";
}

void collect(const std::string &root, const std::string &relative, std::vector<std::string> &out) {
    NSString *dir = [NSString stringWithUTF8String:(root + relative).c_str()];
    NSDirectoryEnumerator *walk = [NSFileManager.defaultManager enumeratorAtPath:dir];
    for (NSString *item in walk) {
        BOOL isDir = NO;
        [NSFileManager.defaultManager fileExistsAtPath:[dir stringByAppendingPathComponent:item] isDirectory:&isDir];
        // A folder is kept as its name with a closing "/" (and no bytes): a game can make an
        // empty folder and expect to find it again.
        out.push_back(relative + item.UTF8String + (isDir ? "/" : ""));
    }
}

bool packSave(const std::vector<std::string> &folders, const std::string &path) {
    const std::string root = sdRoot();
    std::vector<std::string> files;
    for (const auto &folder : folders) collect(root, folder, files);
    std::sort(files.begin(), files.end());
    if (files.empty()) return true;   // nothing saved yet: leave any file there alone

    const std::string temp = path + ".tmp";
    {
        std::ofstream out(temp, std::ios::binary | std::ios::trunc);
        if (!out) return false;
        out.write(kSaveMagic, sizeof kSaveMagic);
        for (const auto &file : files) {
            std::vector<char> bytes;
            if (file.back() != '/') {
                std::ifstream in(root + file, std::ios::binary);
                bytes.assign(std::istreambuf_iterator<char>(in), std::istreambuf_iterator<char>());
            }
            const uint32_t nameLength = uint32_t(file.size());
            const uint64_t size = bytes.size();
            out.write(reinterpret_cast<const char *>(&nameLength), 4);
            out.write(file.data(), nameLength);
            out.write(reinterpret_cast<const char *>(&size), 8);
            out.write(bytes.data(), std::streamsize(size));
        }
        if (!out.good()) return false;
    }
    return std::rename(temp.c_str(), path.c_str()) == 0;
}

/// Replaces the save folders with what's in the file. Missing file: the
/// folders are cleared, so a game never sees another copy's leftovers.
bool unpackSave(const std::vector<std::string> &folders, const std::string &path) {
    const std::string root = sdRoot();
    std::ifstream in(path, std::ios::binary);
    if (!in) {
        for (const auto &folder : folders) FileUtil::DeleteDirRecursively(root + folder);
        return true;
    }
    char magic[8];
    if (!in.read(magic, 8) || memcmp(magic, kSaveMagic, 8) != 0) return false;
    for (const auto &folder : folders) FileUtil::DeleteDirRecursively(root + folder);
    for (;;) {
        uint32_t nameLength = 0;
        if (!in.read(reinterpret_cast<char *>(&nameLength), 4)) break;   // end of file
        if (nameLength == 0 || nameLength > 1024) return false;
        std::string name(nameLength, '\0');
        uint64_t size = 0;
        if (!in.read(name.data(), nameLength) || !in.read(reinterpret_cast<char *>(&size), 8)) return false;
        if (name.find("..") != std::string::npos || name[0] == '/') return false;
        bool known = false;
        for (const auto &folder : folders) known |= name.rfind(folder, 0) == 0;
        if (!known || size > (512ull << 20)) return false;
        std::vector<char> bytes(size);
        if (!in.read(bytes.data(), std::streamsize(size))) return false;
        const std::string target = root + name;
        if (name.back() == '/') {
            if (!FileUtil::CreateFullPath(target)) return false;
            continue;
        }
        FileUtil::CreateFullPath(target);
        std::ofstream out(target, std::ios::binary | std::ios::trunc);
        out.write(bytes.data(), std::streamsize(size));
        if (!out.good()) return false;
    }
    return true;
}

bool setUpOnce();

/// Runs a game's save through the steps a game takes (format, create, write, flush, close,
/// folders), then through PocketPlay's packing into one file and back, against the real
/// folder layout under `user_dir`. Writes a line per step to `report`; true if all pass.
bool selfTestSaves(const std::string &userDir, std::string &report) {
    bool ok = true;
    auto step = [&](const std::string &name, bool passed, const std::string &detail = "") {
        report += (passed ? "ok   " : "FAIL ") + name + (detail.empty() ? "" : " (" + detail + ")") + "\n";
        ok &= passed;
    };
    auto hex = [](u32 v) { char b[16]; snprintf(b, sizeof b, "0x%08x", v); return std::string(b); };
    std::string dir = userDir;
    if (dir.back() != '/') dir += '/';
    step("user folder", FileUtil::CreateFullPath(dir) && FileUtil::IsDirectory(dir), dir);
    FileUtil::SetUserPath(dir);
    setUpOnce();
    const std::string sdmc = FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir);
    const u64 programId = 0x0004000000054000ull;
    using Service::FS::ArchiveIdCode;
    FileSys::ArchiveSource_SDSaveData source(sdmc);
    const std::string mount = FileSys::ArchiveSource_SDSaveData::GetSaveDataPathFor(sdmc, programId);
    FileUtil::DeleteDirRecursively(sdRoot());

    // A state made before the app's folder moved names the old folder; loading it has to
    // land in the current one (or the game saves into a folder that's gone, and hangs).
    {
        const std::string user = FileUtil::GetUserPath(FileUtil::UserPath::UserDir);
        const auto at = user.find("/Containers/Data/Application/");
        if (at == std::string::npos) {
            step("app folder in the path", false, user);
        } else {
            const auto idEnd = user.find('/', at + 29);
            const std::string old = user.substr(0, at + 29) + "00000000-0000-0000-0000-000000000000" + user.substr(idEnd);
            const std::string saved = old + "sdmc/Nintendo 3DS/x/y/title/00040000/00054000/data/00000001/";
            const std::string loaded = FileUtil::SerializePath(saved, false);
            step("a state's old folder moves to the current one", loaded == user + "sdmc/Nintendo 3DS/x/y/title/00040000/00054000/data/00000001/", loaded);
            const std::string here = FileUtil::SerializePath(FileUtil::SerializePath(mount, true), false);
            step("a state's path round trip", here == mount, here);
        }
    }

    auto fresh = source.Open(ArchiveIdCode::SaveData, FileSys::Path(""), programId);
    step("a new save isn't formatted yet", fresh.Failed(), fresh.Failed() ? hex(fresh.Code().raw) : "opened");
    FileSys::ArchiveFormatInfo info{};
    info.total_size = 0x100000; info.number_directories = 10; info.number_files = 10; info.duplicate_data = 0;
    auto formatted = source.Format(programId, info, ArchiveIdCode::SaveData, FileSys::Path(""), 0, 0);
    step("format", formatted.IsSuccess(), hex(formatted.raw));
    step("save folder made", FileUtil::IsDirectory(mount), mount);
    auto formatInfo = source.GetFormatInfo(programId, ArchiveIdCode::SaveData, FileSys::Path(""));
    step("format info", formatInfo.Succeeded() && formatInfo->total_size == info.total_size);

    std::vector<u8> bytes(0x2000);
    for (size_t i = 0; i < bytes.size(); i++) bytes[i] = u8(i * 7 + 3);
    {
        auto archive = source.Open(ArchiveIdCode::SaveData, FileSys::Path(""), programId);
        step("open", archive.Succeeded(), archive.Succeeded() ? "" : hex(archive.Code().raw));
        if (!archive.Succeeded()) return false;
        auto &a = *archive.Unwrap();
        step("create file", a.CreateFile("/GameData.bin", bytes.size()).IsSuccess());
        FileSys::Mode mode; mode.read_flag.Assign(1); mode.write_flag.Assign(1);
        auto file = a.OpenFile("/GameData.bin", mode);
        step("open file", file.Succeeded());
        if (file.Succeeded()) {
            auto &f = *file.Unwrap();
            auto written = f.Write(0, bytes.size(), true, true, bytes.data());
            step("write + flush", written.Succeeded() && *written == bytes.size());
            f.Flush();
            std::vector<u8> back(bytes.size());
            auto read = f.Read(0, back.size(), back.data());
            step("read back", read.Succeeded() && back == bytes);
            step("close", f.Close());
        }
        step("create folder", a.CreateDirectory("/backup").IsSuccess());
        step("create file in folder", a.CreateFile("/backup/GameData.bin", 16).IsSuccess());
        step("create empty folder", a.CreateDirectory("/empty").IsSuccess());
        auto openDir = a.OpenDirectory("/backup");
        step("open folder", openDir.Succeeded());
        auto notDir = a.OpenDirectory("/GameData.bin");
        step("a file opened as a folder is refused", notDir.Failed(), notDir.Failed() ? hex(notDir.Code().raw) : "opened");
        step("rename", a.RenameFile("/backup/GameData.bin", "/backup/Old.bin").IsSuccess());
        step("delete", a.DeleteFile("/backup/Old.bin").IsSuccess());
    }

    // PocketPlay's one-file save, and back, as when the game is closed and opened again.
    std::vector<std::string> folders;
    char folder[64];
    snprintf(folder, sizeof folder, "title/%08x/%08x/data/", u32(programId >> 32), u32(programId));
    folders.push_back(folder);
    const std::string packed = dir + "selftest.sav";
    std::remove(packed.c_str());
    step("pack", packSave(folders, packed));
    step("unpack", unpackSave(folders, packed));
    std::remove(packed.c_str());
    {
        auto archive = source.Open(ArchiveIdCode::SaveData, FileSys::Path(""), programId);
        step("open after unpacking", archive.Succeeded(), archive.Succeeded() ? "" : hex(archive.Code().raw));
        if (archive.Succeeded()) {
            auto &a = *archive.Unwrap();
            FileSys::Mode mode; mode.read_flag.Assign(1);
            auto file = a.OpenFile("/GameData.bin", mode);
            std::vector<u8> back(bytes.size());
            step("save intact after unpacking", file.Succeeded() && (*file)->Read(0, back.size(), back.data()).Succeeded() && back == bytes);
            step("folder kept", a.OpenDirectory("/backup").Succeeded());
            step("empty folder kept", a.OpenDirectory("/empty").Succeeded());
        }
        auto formatInfo = source.GetFormatInfo(programId, ArchiveIdCode::SaveData, FileSys::Path(""));
        step("format info kept", formatInfo.Succeeded());
    }
    FileUtil::DeleteDirRecursively(sdRoot());
    return ok;
}

void setError(char *error, size_t length, const std::string &message) {
    if (error && length) snprintf(error, length, "%s", message.c_str());
}

std::string loadMessage(Core::System::ResultStatus status, const std::string &details) {
    using S = Core::System::ResultStatus;
    switch (status) {
    case S::ErrorGetLoader:
    case S::ErrorLoader_ErrorInvalidFormat:
        return "This isn't a 3DS game PocketPlay can open.";
    case S::ErrorLoader_ErrorEncrypted:
        return "This game is encrypted. PocketPlay can only open 3DS games that have been decrypted.";
    case S::ErrorLoader_ErrorGbaTitle:
        return "This is a Game Boy Advance game packaged for the 3DS. Open the GBA game itself instead.";
    case S::ErrorSystemFiles:
        return "This game needs 3DS system files, which PocketPlay doesn't include." +
               (details.empty() ? std::string() : " (" + details + ")");
    case S::ErrorN3DSApplication:
        return "This game needs the newer model of the console.";
    default:
        return "The 3DS core couldn't start this game" + (details.empty() ? std::string(".") : ": " + details);
    }
}

bool setUpOnce() {
    static bool done = false;
    if (done) return true;
    done = true;
    // PP_3DS_LOG (a log filter such as "*:Info Service.FS:Trace"), for finding a fault on
    // a phone: every line is written out at once and also to the console.
    const char *logFilter = getenv("PP_3DS_LOG");
    if (logFilter) {
        Settings::values.log_filter = std::string(logFilter);
        Settings::values.instant_debug_log = true;
    }
    Common::Log::Initialize();
    Common::Log::Start();
    if (logFilter) Common::Log::SetColorConsoleBackendEnabled(true);
    for (const auto &module : Service::service_module_map)
        Settings::values.lle_modules.emplace(module.name, false);
    Input::RegisterFactory<Input::ButtonDevice>("pocketplay", std::make_shared<ButtonFactory>());
    Input::RegisterFactory<Input::AnalogDevice>("pocketplay", std::make_shared<StickFactory>());
    AudioCore::external_sink_factory = [] { return std::unique_ptr<AudioCore::Sink>(new Sink()); };
    Vulkan::present_to_window = false;

    auto &v = Settings::values;
    v.use_cpu_jit = false;                 // no JIT on iOS
    // File reads run on the emulation thread. Off this, a read hands the game's thread
    // to a host thread and waits to be woken; that wake-up could go missing here, so
    // a save (Super Mario 3D Land's) waited for ever.
    v.deterministic_async_operations = true;
    v.use_fastinterp = true;
    v.use_shader_jit = false;
    v.graphics_api = Settings::GraphicsAPI::Vulkan;
    v.use_hw_shader = true;                // 3DS shaders run on the GPU
    v.async_shader_compilation = false;
    v.async_presentation = false;
    v.use_vsync = false;
    v.resolution_factor = 1;
    v.frame_limit = 0;                     // PocketPlay paces frames itself
    v.layout_option = Settings::LayoutOption::Default;
    v.swap_screen = false;
    v.upright_screen = false;
    v.render_3d = Settings::StereoRenderOption::Off;
    v.output_type = AudioCore::SinkType::Null;   // replaced by `Sink` above
    v.input_type = AudioCore::InputType::Null;
    v.enable_audio_stretching = false;
    v.lle_applets = false;                 // no console system software
    v.is_new_3ds = true;
    v.region_value = Settings::REGION_VALUE_AUTO_SELECT;
    v.use_virtual_sd = true;
    v.use_disk_shader_cache = true;
    v.init_clock = Settings::InitClock::SystemTime;

    auto &profile = v.current_input_profile;
    for (int i = 0; i < Settings::NativeButton::NumButtons; i++)
        profile.buttons[i] = "engine:pocketplay,mask:" + std::to_string(maskFor(i));
    profile.analogs[Settings::NativeAnalog::CirclePad] = "engine:pocketplay";
    profile.analogs[Settings::NativeAnalog::CStick] = "engine:pocketplay_none";
    profile.motion_device = "engine:pocketplay_none";
    profile.touch_device = "engine:emu_window";
    profile.use_touch_from_button = false;
    return true;
}

}   // namespace

// MARK: - Core

struct N3DSCore {
    std::unique_ptr<Window> window;
    std::string savePath;
    std::vector<std::string> saveFolders;
    std::string title;
    /// The drawing resolution this game was opened with (1-3 times the console's).
    unsigned scale = 1;
    std::vector<uint32_t> frame;
    std::vector<uint32_t> capture;
    Layout::FramebufferLayout layout;
    bool touching = false;
    /// Set by Azahar when it has copied a frame into `capture`.
    std::atomic<bool> captured{false};
};

static N3DSCore *active = nullptr;
static unsigned nextScale = 1;

void n3ds_set_resolution(unsigned factor) { nextScale = std::clamp(factor, 1u, 3u); }

void n3ds_video_size(const N3DSCore *core, unsigned *width, unsigned *height) {
    const unsigned scale = core ? core->scale : 1;
    *width = N3DSFrameWidth * scale;
    *height = N3DSFrameHeight * scale;
}

const char *n3ds_version(void) { return Common::g_build_version[0] ? Common::g_build_version : "2127.1"; }

bool n3ds_is_game(const char *path) {
    if (!path) return false;
    const auto type = Loader::IdentifyFile(std::string(path));
    switch (type) {
    case Loader::FileType::CCI:
    case Loader::FileType::CXI:
    case Loader::FileType::CIA:
    case Loader::FileType::THREEDSX:
        return true;
    default:
        return false;
    }
}

N3DSCore *n3ds_create(const char *rom_path, const char *save_path, const char *user_dir,
                      unsigned sample_rate, char *error, size_t error_len) {
#if TARGET_OS_SIMULATOR
    // The simulator's Metal lacks what MoltenVK needs for this renderer, and
    // would stop the app; say so instead.
    (void)rom_path; (void)save_path; (void)user_dir; (void)sample_rate;
    setError(error, error_len, "3DS games run on a real iPhone or iPad, not in the simulator.");
    return nullptr;
#endif
    if (active) {
        setError(error, error_len, "Another 3DS game is already running.");
        return nullptr;
    }
    if (!rom_path || !user_dir) {
        setError(error, error_len, "No game or folder given.");
        return nullptr;
    }
    std::string dir = user_dir;
    if (dir.back() != '/') dir += '/';
    FileUtil::CreateFullPath(dir);
    FileUtil::SetUserPath(dir);
    setUpOnce();

    auto core = std::make_unique<N3DSCore>();
    core->scale = nextScale;
    core->frame.assign(size_t(N3DSFrameWidth * core->scale) * N3DSFrameHeight * core->scale, 0);
    core->capture.assign(core->frame.size(), 0);
    Settings::values.resolution_factor = core->scale;
    core->savePath = save_path ? save_path : "";
    audio.outputRate = sample_rate ? sample_rate : 48000;
    audio.multiplier = 1;
    audio.reset();
    pad.keys = 0;
    pad.x = 0;
    pad.y = 0;

    // The save has to be in place before the game starts, so the title's IDs
    // are read from the file first.
    auto loader = Loader::GetLoader(rom_path);
    if (!loader) {
        setError(error, error_len, loadMessage(Core::System::ResultStatus::ErrorGetLoader, ""));
        return nullptr;
    }
    u64 programId = 0, extdataId = 0;
    if (loader->ReadProgramId(programId) == Loader::ResultStatus::Success && programId) {
        const std::string root = sdRoot();
        char folder[64];
        snprintf(folder, sizeof folder, "title/%08x/%08x/data/", u32(programId >> 32), u32(programId));
        core->saveFolders.push_back(folder);
        if (loader->ReadExtdataId(extdataId) == Loader::ResultStatus::Success && extdataId) {
            std::string path = FileSys::GetExtDataPathFromId(FileUtil::GetUserPath(FileUtil::UserPath::SDMCDir), extdataId);
            if (path.rfind(root, 0) == 0) core->saveFolders.push_back(path.substr(root.size()));
        }
    }
    loader.reset();
    if (!core->savePath.empty() && !core->saveFolders.empty() && !unpackSave(core->saveFolders, core->savePath)) {
        setError(error, error_len, "The save file for this game couldn't be read.");
        return nullptr;
    }

    core->window = std::make_unique<Window>(core->scale);
    auto &system = Core::System::GetInstance();
    Frontend::RegisterDefaultApplets(system);
    system.RegisterImageInterface(std::make_shared<Frontend::ImageInterface>());
    const auto status = system.Load(*core->window, rom_path);
    if (status != Core::System::ResultStatus::Success) {
        setError(error, error_len, loadMessage(status, system.GetStatusDetails()));
        system.Shutdown();
        return nullptr;
    }
    system.RegisterCoreLoopThreadId();

    std::string title;
    if (system.GetAppLoader().ReadTitle(title, true) == Loader::ResultStatus::Success) core->title = title;
    core->layout = Layout::DefaultFrameLayout(N3DSFrameWidth * core->scale, N3DSFrameHeight * core->scale, false, false);
    active = core.get();
    return core.release();
}

void n3ds_destroy(N3DSCore *core) {
    if (!core) return;
    if (active == core) {
        // Let go of the one-game lock even if the save can't be packed or shutdown throws.
        active = nullptr;
        try { n3ds_flush_save(core); } catch (...) {}
        try { Core::System::GetInstance().Shutdown(); } catch (...) {}
    }
    delete core;
}

void n3ds_game_title(const N3DSCore *core, char *out, size_t out_len) {
    if (out && out_len) snprintf(out, out_len, "%s", core ? core->title.c_str() : "");
}

const uint32_t *n3ds_framebuffer(const N3DSCore *core) { return core ? core->frame.data() : nullptr; }

double n3ds_frames_per_second(const N3DSCore *) { return kFramesPerSecond; }

void n3ds_set_keys(N3DSCore *, uint32_t keys) { pad.keys = keys; }

void n3ds_set_circle_pad(N3DSCore *, float x, float y) {
    pad.x = std::clamp(x, -1.0f, 1.0f);
    pad.y = std::clamp(y, -1.0f, 1.0f);
}

void n3ds_touch(N3DSCore *core, int x, int y) {
    if (!core) return;
    const auto &screen = core->layout.bottom_screen;
    const unsigned fx = screen.left + unsigned(std::clamp(x, 0, N3DSBottomWidth - 1)) * screen.GetWidth() / N3DSBottomWidth;
    const unsigned fy = screen.top + unsigned(std::clamp(y, 0, N3DSScreenHeight - 1)) * screen.GetHeight() / N3DSScreenHeight;
    if (core->touching) core->window->TouchMoved(fx, fy);
    else core->touching = core->window->TouchPressed(fx, fy);
}

void n3ds_release_touch(N3DSCore *core) {
    if (!core || !core->touching) return;
    core->window->TouchReleased();
    core->touching = false;
}

/// Copies the frame Azahar just drew (B,G,R,A) into `frame` (R,G,B,X).
static void takeCapture(N3DSCore *core) {
    const size_t count = core->frame.size();
    const uint32_t *in = core->capture.data();
    uint32_t *out = core->frame.data();
    for (size_t i = 0; i < count; i++) {
        const uint32_t p = in[i];
        out[i] = ((p >> 16) & 0xFF) | (p & 0xFF00) | ((p & 0xFF) << 16) | 0xFF000000u;
    }
}

void n3ds_run_frame(N3DSCore *core) {
    if (!core || active != core) return;
    auto &system = Core::System::GetInstance();
    auto &renderer = system.GPU().Renderer();
    if (!renderer.IsScreenshotPending()) {
        renderer.RequestScreenshot(core->capture.data(), [core](bool) { core->captured = true; }, core->layout);
    }
    const u64 start = renderer.GetCurrentFrame();
    // A frame is done when the console reaches its next screen refresh; the
    // cap keeps a game that's stopped refreshing from hanging the thread.
    Core::System::ResultStatus status = Core::System::ResultStatus::Success;
    for (int slice = 0; slice < 4000 && renderer.GetCurrentFrame() == start; slice++) {
        status = system.RunLoop();
        if (status != Core::System::ResultStatus::Success) break;
    }
    const bool got = core->captured.exchange(false);
    if (got) takeCapture(core);
    // A core error is worth a line, once each time it changes.
    static int lastStatus = 0;
    if (int(status) != lastStatus) {
        if (status != Core::System::ResultStatus::Success)
            fprintf(stderr, "[PocketPlay] 3ds: RunLoop status %d\n", int(status));
        lastStatus = int(status);
    }
    // With PP_3DS_HEALTH set, every two seconds: frames run, pictures copied out and the
    // app's memory, which is what found the screenshot leak.
    static const bool health = getenv("PP_3DS_HEALTH") != nullptr;
    if (!health) return;
    static int calls = 0, pictures = 0, stalls = 0;
    calls++; pictures += got; stalls += renderer.GetCurrentFrame() == start;
    if (calls >= 120) {
        task_vm_info_data_t vm{};
        mach_msg_type_number_t count = TASK_VM_INFO_COUNT;
        const double memoryMB = task_info(mach_task_self(), TASK_VM_INFO, (task_info_t)&vm, &count) == KERN_SUCCESS
            ? double(vm.phys_footprint) / 1048576.0 : -1;
        fprintf(stderr, "[PocketPlay] 3ds: frames=%d pictures=%d stalls=%d memory=%.0fMB\n",
                calls, pictures, stalls, memoryMB);
        calls = pictures = stalls = 0;
    }
}

void n3ds_reset(N3DSCore *core) {
    if (!core || active != core) return;
    Core::System::GetInstance().Reset();
}

void n3ds_set_speed(N3DSCore *, unsigned multiplier) {
    std::lock_guard<std::mutex> guard(audio.lock);
    audio.multiplier = std::max(1u, multiplier);
}

size_t n3ds_read_audio(N3DSCore *, int16_t *out, size_t max_frames) { return audio.read(out, max_frames); }

bool n3ds_flush_save(N3DSCore *core) {
    if (!core || core->savePath.empty() || core->saveFolders.empty()) return true;
    return packSave(core->saveFolders, core->savePath);
}

bool n3ds_save_state(N3DSCore *core, const char *path) {
    if (!core || active != core || !path) return false;
    try {
        const auto data = Core::System::GetInstance().SaveStateBuffer();
        if (data.empty()) return false;
        const std::string temp = std::string(path) + ".tmp";
        {
            std::ofstream out(temp, std::ios::binary | std::ios::trunc);
            out.write(reinterpret_cast<const char *>(data.data()), std::streamsize(data.size()));
            if (!out.good()) return false;
        }
        return std::rename(temp.c_str(), path) == 0;
    } catch (...) {
        return false;
    }
}

bool n3ds_load_state(N3DSCore *core, const char *path) {
    if (!core || active != core || !path) return false;
    std::ifstream in(path, std::ios::binary);
    if (!in) return false;
    std::vector<u8> data((std::istreambuf_iterator<char>(in)), std::istreambuf_iterator<char>());
    try {
        return Core::System::GetInstance().LoadStateBuffer(std::move(data));
    } catch (...) {
        return false;
    }
}

bool n3ds_self_test_saves(const char *user_dir, char *report, size_t report_len) {
    if (!user_dir || active) return false;
    std::string text;
    const bool ok = selfTestSaves(user_dir, text);
    if (report && report_len) snprintf(report, report_len, "%s", text.c_str());
    return ok;
}
