// Standalone test. Link with core objects except app_menus.cpp.obj.
#include "../core/app_menus.cpp"
#include <filesystem>
#include <cstdio>
using namespace jinc;
int main()
{
    winrt::init_apartment();
    const auto id = std::to_wstring(GetCurrentProcessId()) + L"-" + std::to_wstring(GetTickCount64());
    auto dir = std::filesystem::current_path() / (L"unpin-check-" + id);
    if (!std::filesystem::create_directory(dir)) return 1;
    HWND host = CreateWindowW(L"STATIC", L"Jinc Test", 0, 0, 0, 0, 0, HWND_MESSAGE, nullptr, GetModuleHandleW(nullptr), nullptr);
    if (!host) return 10;
    auto file = (dir / L"settings.json").wstring();
    PinnedApp air{L"AirFlash", L"D:\\Apps\\AirFlash.exe", {}, {}};
    PinnedApp other{L"AirFlash Other", air.path, L"--profile 2", {}};
    Settings initial;
    initial.pins = std::vector<PinnedApp>{air, other};
    {
        SettingsServer server(nullptr, initial, L"\\\\.\\pipe\\Jinc.Test.Unpin-" + id, file);
        AppCommandContext ctx{};
        ctx.env.server = &server;
        ctx.target.pinned = true;
        ctx.target.pinIndex = 0;
        ctx.target.pinTarget = air.path;
        ctx.target.pin = air;
        ctx.target.name = air.name;
        ctx.env.host = host;
        ctx.target.pinIndex = 1; // stale position points at the other profile
        if (MenuPin(ctx.env, ctx.target) != air) return 5;
        TaskModel tasks(host, [] {}, [](const std::wstring&) { return false; });
        tasks.SetPins(*initial.pins);
        tasks.SetShowRunning(false);
        auto pins = tasks.Snapshot();
        if (pins.size() != 2) return 6;
        ctx.env.tasks = &tasks;
        ctx.target.key = pins.front().key;
        ctx.target.pin = {};
        ctx.pinnedEntry = MenuPin(ctx.env, ctx.target);
        if (ctx.pinnedEntry != air) return 7;
        std::vector<JumpItem> listed;
        const auto options = BuildAppMenuEntries({}, ctx.target, air.path, true, {}, {}, listed);
        const auto cmd = std::ranges::find_if(options, [](const MenuEntry& e) { return e.id == CmdUnpin; });
        if (cmd == options.end() || cmd->disabled) return 2;
        ExecuteAppMenuCommand(ctx, cmd->id);
        auto saved = LoadSettingsFrom(file);
        if (saved.pins != std::vector<PinnedApp>{other} || saved.pins != server.Current().pins) return 3;
        if (tasks.Snapshot().size() != 1 || tasks.PinnedEntry(tasks.Snapshot().front().key) != other) return 8;
        ctx.pinnedEntry = other;
        ctx.target.pin = other;
        ExecuteAppMenuCommand(ctx, cmd->id);
        saved = LoadSettingsFrom(file);
        if (!saved.pins || !saved.pins->empty() || saved.pins != server.Current().pins) return 4;
    }
    {
        SettingsServer locked(nullptr, initial, L"\\\\.\\pipe\\Jinc.Test.Locked-" + id, file + L"\\bad.json");
        AppCommandContext ctx{};
        ctx.env.host = host;
        ctx.env.server = &locked;
        ctx.pinnedEntry = air;
        ExecuteAppMenuCommand(ctx, CmdUnpin);
        if (locked.Current().pins != initial.pins) return 9;
    }
    MSG msg{};
    int count = 0;
    while (PeekMessageW(&msg, host, WM_NOTICE, WM_NOTICE, PM_REMOVE)) {
        auto n = TakePosted<Notice>(msg.lParam);
        if (!n || n->body.empty() || n->countUnread) return 11;
        ++count;
    }
    if (count != 3) return 12;
    {
        SystemStatusReader reader(host, WM_APP + 701, WM_APP + 702);
        for (int i = 0; i < 3; ++i) {
            reader.Refresh();
            auto deadline = GetTickCount64() + 10000;
            while (!PeekMessageW(&msg, host, WM_APP + 701, WM_APP + 701, PM_REMOVE)) {
                if (GetTickCount64() >= deadline) return 13;
                Sleep(10);
            }
            auto snapshot = TakePosted<SystemStatus>(msg.lParam);
            if (!snapshot || snapshot->volume < 0 || snapshot->volume > 100) return 14;
            printf("status %d audio=%d\n", i, int(snapshot->audio));
        }
    }
    DestroyWindow(host);
    std::filesystem::remove(file);
    std::filesystem::remove(dir);
    puts("PASS unpin menu command, separate arguments, last pin, saved settings reload");
}
