#include <windows.h>
#include "settings.h"
#include "log.h"
#include "shell/weather.h"
#include "snapshot_store.h"
#include "accounts/account_store.h"
#include <filesystem>
#include <cstdio>
namespace fs = std::filesystem;
using namespace jinc;

// Only redirect HKCU for this test process. The temporary key must be new.
struct Fixture {
    HKEY key{};
    std::wstring name = L"Software\\JincStorageTest-" + std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64());
    bool created = false;
    bool Init(const std::wstring& path) {
        DWORD disposition{};
        if (RegCreateKeyExW(HKEY_CURRENT_USER, name.c_str(), 0, nullptr, REG_OPTION_VOLATILE, KEY_ALL_ACCESS, nullptr, &key, &disposition) ||
            disposition != REG_CREATED_NEW_KEY) return false;
        created = true;
        HKEY node{};
        for (auto sub : {L"Software", L"Software\\Jinc", L"Software\\Jinc\\Storage"}) {
            if (RegCreateKeyExW(key, sub, 0, nullptr, REG_OPTION_VOLATILE, KEY_ALL_ACCESS, nullptr, &node, nullptr)) return false;
            RegCloseKey(node);
        }
        return RegSetKeyValueW(key,L"Software\\Jinc\\Storage",L"DataRoot",REG_SZ,path.c_str(),DWORD((path.size()+1)*sizeof(wchar_t))) == 0 &&
               RegOverridePredefKey(HKEY_CURRENT_USER,key) == 0;
    }
    ~Fixture() {
        RegOverridePredefKey(HKEY_CURRENT_USER,nullptr);
        if(key) RegCloseKey(key);
        if(created) RegDeleteTreeW(HKEY_CURRENT_USER,name.c_str());
    }
};

int main() {
    auto root = fs::current_path() / (L"storage-runtime-" + std::to_wstring(GetTickCount64())) / L"测试数据" / L"JincData";
    if (!fs::create_directories(root / "Profile")) return 1;
    winrt::init_apartment(winrt::apartment_type::multi_threaded);
    Fixture registry;
    if (!registry.Init(root.wstring())) return 2;
    HANDLE marker=CreateFileW((root/L".jinc-storage-v1").c_str(), GENERIC_WRITE,0,nullptr,CREATE_NEW,FILE_ATTRIBUTE_NORMAL,nullptr);
    if (marker==INVALID_HANDLE_VALUE) return 3;
    CloseHandle(marker);
    if (DataDirectory()!=root/"Profile" || SettingsPath()!=root/"Profile/settings.json") return 4;
    if (!SaveSettings(Settings{})) return 5;
    Log(L"isolated test");
    if (!FlushLog(3000) || !fs::exists(root/"Logs/core.log")) return 6;
    SnapshotStore store(DataDirectory());
    auto snap=store.Create(L"isolated",false);
    std::wstring text;
    if (!snap || !store.ReadFile(snap->id,L"settings.json",text) || text.empty()) return 7;
    if (WeatherCachePath()!=root/"Cache/weather.json" || !WriteTextFile(WeatherCachePath(),L"{}")) return 8;
    accounts::AccountStore db{};
    db.file=fs::path(StorageDirectory(L"Accounts"))/L"accounts.sqlite3";
    std::wstring error;
    if (db.file!=root/"Accounts/accounts.sqlite3" || !db.Save(error) || !db.Load(error)) return 9;
    if (StorageDirectory(L"Plugins",L"PluginCenter")!=root/"Plugins") return 10;
    ShutdownLog();
    puts("PASS settings, snapshot readback, log, weather, empty SQLite write/read, plugin path");
    return 0;
}
