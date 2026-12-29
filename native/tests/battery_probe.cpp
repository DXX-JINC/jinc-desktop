#include "shell/battery_probe.h"
#include <cstdio>

int wmain(int argc, wchar_t** argv)
{
    wchar_t exe[MAX_PATH]{}, channel[128]{};
    GetModuleFileNameW(nullptr, exe, MAX_PATH);
    const std::wstring dir = std::wstring(exe).substr(0, std::wstring(exe).find_last_of(L"\\"));
    const auto never = [] { return false; };
    if (argc == 1) {
        swprintf_s(channel, L"Local\\JincProbeTest-%lu", GetCurrentProcessId());
        SetEnvironmentVariableW(L"JINC_TEST_PROBE", channel);
    } else GetEnvironmentVariableW(L"JINC_TEST_PROBE", channel, 128);
    winrt::handle mapping{CreateFileMappingW(INVALID_HANDLE_VALUE, nullptr, PAGE_READWRITE, 0, 16, channel)};
    auto data = static_cast<volatile LONG*>(MapViewOfFile(mapping.get(), FILE_MAP_ALL_ACCESS, 0, 0, 16));
    if (!data) return 1;
    if (argc > 1 && std::wstring(argv[1]) == L"list") {
        InterlockedExchange(data, static_cast<LONG>(GetCurrentProcessId()));
        if (data[1]) Sleep(20000);
        std::printf("ok");
        return 0;
    }
    if (argc > 1) {
        jinc::RunBatteryProbe(exe, dir, [&] { if (data[0]) ExitProcess(73); return false; }, never);
        return 2;
    }
    const auto gone = [&] {
        if (!data[0]) return false;
        winrt::handle proc{OpenProcess(SYNCHRONIZE, FALSE, data[0])};
        return !proc || WaitForSingleObject(proc.get(), 1500) == WAIT_OBJECT_0;
    };
    if (jinc::RunBatteryProbe(exe, dir, never, never) != "ok" || !gone()) return 3;
    data[0] = 0;
    jinc::RunBatteryProbe(exe, dir, never, [] { return true; });
    if (data[0]) return 4;
    data[1] = 1;
    auto start = GetTickCount64();
    jinc::RunBatteryProbe(exe, dir, never, [&] { return data[0] != 0; });
    if (!gone() || GetTickCount64() - start > 2500) return 5;
    data[0] = 0;
    PROCESS_INFORMATION pi{};
    STARTUPINFOW si{};
    si.cb = sizeof(si);
    std::wstring cmd = L"\"" + std::wstring(exe) + L"\" crash";
    if (!CreateProcessW(exe, cmd.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi)) return 6;
    winrt::handle parent{pi.hProcess}, thread{pi.hThread};
    DWORD code{};
    if (WaitForSingleObject(parent.get(), 4000) != WAIT_OBJECT_0 || !GetExitCodeProcess(parent.get(), &code) || code != 73 || !gone()) return 7;
    data[0] = 0;
    start = GetTickCount64();
    jinc::RunBatteryProbe(exe, dir, never, never);
    if (!gone() || GetTickCount64() - start > 17500) return 8;
    puts("PASS normal output, disabled, cancelled while running, parent exit, timeout");
    return 0;
}
