#include "shell/bluetooth_batteries.h"

#include "log.h"
#include "settings.h"
#include "shell/battery_digest.h"
#include "shell/battery_probe.h"
#include "shell/plugin_key.h"
#include <bcrypt.h>
#include "win32_path.h"
#include "shell/octans_battery_json.h"
#include <functional>

#include <cfgmgr32.h>
#include <initguid.h> // the DEVPKEY_ constants defined here
#include <devpkey.h>
#include <setupapi.h>

#include <algorithm>
#include <chrono>
#include <map>

namespace jinc {

namespace {

constexpr auto kEvery = std::chrono::seconds(30);

// The battery level Windows keeps for a Bluetooth device (a byte, 0..100): on the device of a
// Bluetooth LE device, on the hands-free service of a classic headset.
constexpr DEVPROPKEY kBatteryLevel = {{0x104EA319, 0x6EE2, 0x4701, {0xBD, 0x47, 0x8D, 0xDB, 0xF4, 0x25, 0xBB, 0xE5}}, 2};
// Whether a Bluetooth device is connected now (a paired one keeps its last level while it is not).
constexpr DEVPROPKEY kConnected = {{0x83DA6326, 0x97A6, 0x4088, {0x94, 0x53, 0xA1, 0x92, 0x3F, 0x57, 0x3B, 0x29}}, 15};

struct Container {
    std::wstring name;
    bool device = false, connected = false;
    int percent = -1;
    std::wstring category;
    bool keyboard = false, mouse = false;
};

template<typename T> bool Property(HDEVINFO set, SP_DEVINFO_DATA& d, const DEVPROPKEY& key, T& out)
{
    DEVPROPTYPE type = 0;
    return SetupDiGetDevicePropertyW(set, &d, &key, &type, reinterpret_cast<BYTE*>(&out), sizeof(T), nullptr, 0) != FALSE;
}

std::wstring Text(HDEVINFO set, SP_DEVINFO_DATA& d, const DEVPROPKEY& key)
{
    DEVPROPTYPE type = 0;
    DWORD size = 0;
    SetupDiGetDevicePropertyW(set, &d, &key, &type, nullptr, 0, &size, 0);
    if (!size || (type != DEVPROP_TYPE_STRING && type != DEVPROP_TYPE_STRING_LIST))
        return {};
    std::wstring s(size / sizeof(wchar_t), L'\0');
    if (!SetupDiGetDevicePropertyW(set, &d, &key, &type, reinterpret_cast<BYTE*>(s.data()), size, nullptr, 0)) {
        const DWORD err = GetLastError();
        if (err != ERROR_NOT_FOUND)
            Log(L"bluetooth: SetupDiGetDevicePropertyW failed (%lu)", err);
        return {};
    }
    s.resize(wcslen(s.c_str())); // the first string of a list
    return s;
}

BluetoothKind KindOf(const Container& c)
{
    const std::wstring& k = c.category;
    if (k.starts_with(L"Communication.Headset") || k.starts_with(L"Multimedia.Headphone") || k.starts_with(L"Multimedia.Speaker") ||
        k.find(L"Audio") != std::wstring::npos)
        return BluetoothKind::Headset;
    if (k.starts_with(L"Input.Gaming"))
        return BluetoothKind::Gamepad;
    if (k.starts_with(L"Input.Pen"))
        return BluetoothKind::Pen;
    if (k.starts_with(L"Communication.Phone"))
        return BluetoothKind::Phone;
    if (k.starts_with(L"Input.Keyboard") || c.keyboard)
        return BluetoothKind::Keyboard;
    if (k.starts_with(L"Input.Mouse") || k.starts_with(L"Input.Touchpad") || c.mouse)
        return BluetoothKind::Mouse;
    return BluetoothKind::Other;
}

// Signed plugin envelope: 8-byte kind, 3 little-endian uint16s, ZIP and CLI digests, P1363 signature.
bool SignedBattery(const std::wstring& exe, const unsigned char (&hash)[32])
{
    winrt::handle file{CreateFileW((exe + L".sig").c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr)};
    unsigned char header[142]{}, digest[32]{};
    DWORD read = 0;
    if (!file || !ReadFile(file.get(), header, sizeof(header), &read, nullptr) || read != sizeof(header) ||
        memcmp(header, "JINC020B", 8) != 0 || memcmp(header + 46, hash, 32) != 0 ||
        BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, header, 78, digest, sizeof(digest)) < 0)
        return false;
    BCRYPT_KEY_HANDLE key = nullptr;
    if (BCryptImportKeyPair(BCRYPT_ECDSA_P256_ALG_HANDLE, nullptr, BCRYPT_ECCPUBLIC_BLOB, &key,
            const_cast<unsigned char*>(kPluginKey), sizeof(kPluginKey), 0) < 0)
        return false;
    const bool valid = BCryptVerifySignature(key, nullptr, digest, sizeof(digest), header + 78, 64, 0) >= 0;
    BCryptDestroyKey(key);
    return valid;
}

// Prefer the verified user package. Keep the bundled CLI as an upgrade fallback only.
std::string RunOctans(const std::function<bool()>& cancelled)
{
    const auto root = StorageDirectory(L"Plugins", L"PluginCenter") + L"\\";
    const auto disabled = [stop = root + L"Battery.disabled", removed = root + L"Battery.removed"] {
        return GetFileAttributesW(stop.c_str()) != INVALID_FILE_ATTRIBUTES || GetFileAttributesW(removed.c_str()) != INVALID_FILE_ATTRIBUTES;
    };
    if (cancelled() || disabled())
        return {};
    std::wstring dir = root + L"Battery";
    std::wstring exe = dir + L"\\Jinc.Battery.exe";
    winrt::handle locked;
    if (GetFileAttributesW(exe.c_str()) != INVALID_FILE_ATTRIBUTES) {
        locked.attach(CreateFileW(exe.c_str(), GENERIC_READ, FILE_SHARE_READ, nullptr, OPEN_EXISTING, 0, nullptr));
        LARGE_INTEGER size{};
        if (!locked || !GetFileSizeEx(locked.get(), &size) || size.QuadPart <= 0 || size.QuadPart > 4194304)
            return {};
        const auto length = static_cast<DWORD>(size.QuadPart);
        std::vector<unsigned char> data(length);
        DWORD count = 0;
        unsigned char hash[32]{};
        if (!ReadFile(locked.get(), data.data(), length, &count, nullptr) || count != length ||
            BCryptHash(BCRYPT_SHA256_ALG_HANDLE, nullptr, 0, data.data(), length, hash, sizeof(hash)) < 0 ||
            (!std::ranges::equal(hash, kBatteryDigest) && !SignedBattery(exe, hash)))
            return {};
    } else {
        const auto module = ModulePath();
        const auto slash = module.find_last_of(L"\\/");
        if (slash == std::wstring::npos)
            return {};
        dir = module.substr(0, slash) + L"\\JincBattery";
        exe = dir + L"\\Jinc.Battery.exe";
        if (GetFileAttributesW(exe.c_str()) == INVALID_FILE_ATTRIBUTES)
            return {};
    }
    return RunBatteryProbe(exe, dir, cancelled, disabled);
}

} // namespace

std::vector<BluetoothBattery> ReadBluetoothBatteries()
{
    // Every device present, grouped by the physical thing it belongs to (its container): the
    // Bluetooth device itself gives the name and whether it is connected, any of its parts the
    // battery, its keyboard or mouse (HID) parts what it is.
    std::map<GUID, Container, decltype([](const GUID& a, const GUID& b) { return memcmp(&a, &b, sizeof(GUID)) < 0; })> containers;
    HDEVINFO set = SetupDiGetClassDevsW(nullptr, nullptr, nullptr, DIGCF_ALLCLASSES | DIGCF_PRESENT);
    if (set == INVALID_HANDLE_VALUE) {
        Log(L"bluetooth: SetupDiGetClassDevsW failed (%lu)", GetLastError());
        return {};
    }
    SP_DEVINFO_DATA d{sizeof(d)};
    wchar_t id[MAX_DEVICE_ID_LEN];
    for (DWORD i = 0; SetupDiEnumDeviceInfo(set, i, &d); ++i) {
        GUID container{};
        if (!Property(set, d, DEVPKEY_Device_ContainerId, container) || !SetupDiGetDeviceInstanceIdW(set, &d, id, MAX_DEVICE_ID_LEN, nullptr))
            continue;
        const std::wstring instance = id;
        const bool bluetooth = instance.starts_with(L"BTHENUM\\") || instance.starts_with(L"BTHLE\\") || instance.starts_with(L"BTHLEDEVICE\\");
        if (!bluetooth && !instance.starts_with(L"HID\\"))
            continue;
        Container& c = containers[container];
        if (bluetooth) {
            BYTE level = 0;
            if (Property(set, d, kBatteryLevel, level) && level <= 100)
                c.percent = std::max(c.percent, int(level));
        }
        if (instance.starts_with(L"BTHENUM\\DEV_") || instance.starts_with(L"BTHLE\\DEV_")) {
            c.device = true;
            DEVPROP_BOOLEAN on = DEVPROP_FALSE;
            c.connected |= Property(set, d, kConnected, on) && on == DEVPROP_TRUE;
            std::wstring name = Text(set, d, DEVPKEY_Device_FriendlyName);
            if (name.empty())
                name = Text(set, d, DEVPKEY_NAME);
            if (!name.empty())
                c.name = std::move(name);
            std::wstring category = Text(set, d, DEVPKEY_DeviceContainer_Category);
            if (!category.empty())
                c.category = std::move(category);
        }
        const std::wstring cls = Text(set, d, DEVPKEY_Device_Class);
        c.keyboard |= cls == L"Keyboard";
        c.mouse |= cls == L"Mouse";
    }
    if (const DWORD enumErr = GetLastError(); enumErr != ERROR_NO_MORE_ITEMS)
        Log(L"bluetooth: SetupDiEnumDeviceInfo failed (%lu)", enumErr);
    SetupDiDestroyDeviceInfoList(set);
    std::vector<BluetoothBattery> out;
    for (auto& [guid, c] : containers)
        if (c.device && c.connected && c.percent >= 0 && !c.name.empty())
            out.push_back({c.name, KindOf(c), c.percent});
    std::ranges::sort(out, [](const BluetoothBattery& a, const BluetoothBattery& b) { return a.name < b.name; });
    return out;
}

BluetoothBatteries::BluetoothBatteries(HWND notify, UINT message) : notify_(notify), message_(message)
{
}

BluetoothBatteries::~BluetoothBatteries()
{
    {
        std::lock_guard g(lock_);
        quit_ = true;
    }
    wake_.notify_all();
    if (thread_.joinable())
        thread_.join();
}

void BluetoothBatteries::SetActive(bool on)
{
    {
        std::lock_guard g(lock_);
        if (on == active_)
            return;
        if (on && !thread_.joinable())
            thread_ = std::thread([this] { Run(); });
        active_ = on;
    }
    wake_.notify_all();
}

std::vector<BluetoothBattery> BluetoothBatteries::Latest()
{
    std::lock_guard g(lock_);
    return latest_;
}

bool BluetoothBatteries::Read()
{
    std::lock_guard g(lock_);
    return read_;
}

void BluetoothBatteries::Run()
{
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    struct Uninit { ~Uninit() { winrt::uninit_apartment(); } } apartment;
    for (;;) {
        {
            std::unique_lock g(lock_);
            wake_.wait(g, [&] { return quit_ || active_; }); // nothing to read while no such widget shows
            if (quit_)
                return;
        }
        std::vector<BluetoothBattery> now = ReadBluetoothBatteries();
        const auto cancelled = [this] {
            std::lock_guard g(lock_);
            return quit_ || !active_;
        };
        const std::string json = RunOctans(cancelled);
        if (!json.empty()) {
            if (auto devices = ParseOctansBatteryJson(json)) {
                const size_t windowsCount = now.size();
                for (auto& device : *devices) {
                    // Match only Windows Bluetooth readings, never merge two distinct 2.4G devices.
                    const auto windowsEnd = now.begin() + static_cast<std::ptrdiff_t>(windowsCount);
                    auto match = device.bluetooth ? std::find_if(now.begin(), windowsEnd, [&](const BluetoothBattery& b) {
                        return FoldCase(b.name) == FoldCase(device.battery.name);
                    }) : windowsEnd;
                    if (match == windowsEnd) now.push_back(std::move(device.battery));
                    else { match->charging = device.battery.charging; match->full = device.battery.full; }
                }
                std::ranges::stable_sort(now, [](const BluetoothBattery& a, const BluetoothBattery& b) { return a.name < b.name; });
            }
        }
        bool changed;
        {
            std::lock_guard g(lock_);
            changed = !read_ || now.size() != latest_.size() ||
                      !std::equal(now.begin(), now.end(), latest_.begin(), [](const BluetoothBattery& a, const BluetoothBattery& b) {
                          return a.name == b.name && a.kind == b.kind && a.percent == b.percent && a.estimated == b.estimated && a.charging == b.charging && a.full == b.full;
                      });
            latest_ = std::move(now);
            read_ = true;
        }
        if (changed)
            PostMessageW(notify_, message_, 0, 0);
        std::unique_lock g(lock_);
        wake_.wait_for(g, kEvery, [&] { return quit_ || !active_; });
        if (quit_)
            return;
    }
}

} // namespace jinc
