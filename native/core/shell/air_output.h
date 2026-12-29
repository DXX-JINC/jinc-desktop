#pragma once
#include "settings.h"
#include "shell/audio_devices.h"
#include "utf8_util.h"
#include "win32_path.h"
#include <mutex>
#include <sstream>

namespace jinc {
inline std::wstring BundledAirFlash()
{
    auto path = ModulePath();
    path.resize(path.find_last_of(L"\\/") + 1);
    return path + L"AirFlash\\AirFlash.exe";
}

inline bool AirEnabled()
{
    const auto base = DataDirectory() + L"\\PluginCenter\\ext-airflash";
    return GetFileAttributesW((base + L".jincplugin").c_str()) != INVALID_FILE_ATTRIBUTES &&
           GetFileAttributesW((base + L".disabled").c_str()) == INVALID_FILE_ATTRIBUTES &&
           GetFileAttributesW((base + L".removed").c_str()) == INVALID_FILE_ATTRIBUTES;
}

// The signed extension is verified by the companion before the pipe becomes available.
class AirOutputClient {
    std::mutex lock_;
    HANDLE process_ = nullptr, pipe_ = INVALID_HANDLE_VALUE;
    DWORD pid_ = 0;
    ULONGLONG retry_ = 0;
    void Reset()
    {
        if (pipe_ != INVALID_HANDLE_VALUE)
            CloseHandle(pipe_);
        pipe_ = INVALID_HANDLE_VALUE;
        if (process_)
            CloseHandle(process_);
        process_ = nullptr;
    }
    bool Connect()
    {
        if (process_ && WaitForSingleObject(process_, 0) != WAIT_TIMEOUT)
            Reset();
        if (!process_) {
            if (GetTickCount64() < retry_)
                return false;
            retry_ = GetTickCount64() + 5000;
            auto path = ModulePath();
            path.resize(path.find_last_of(L"\\/") + 1);
            path += L"Settings\\Jinc.AirOutput.exe";
            auto cmd = L"\"" + path + L"\" " + std::to_wstring(GetCurrentProcessId()) + L" \"" + DataDirectory() + L"\\PluginCenter\"";
            STARTUPINFOW si{};
            si.cb = sizeof(si);
            PROCESS_INFORMATION pi{};
            if (!CreateProcessW(path.c_str(), cmd.data(), nullptr, nullptr, FALSE, CREATE_NO_WINDOW, nullptr, nullptr, &si, &pi))
                return false;
            CloseHandle(pi.hThread);
            process_ = pi.hProcess;
            pid_ = pi.dwProcessId;
        }
        if (pipe_ == INVALID_HANDLE_VALUE) {
            auto name = L"\\\\.\\pipe\\JincAir-" + std::to_wstring(pid_);
            pipe_ = CreateFileW(name.c_str(), GENERIC_READ | GENERIC_WRITE, 0, nullptr, OPEN_EXISTING, SECURITY_SQOS_PRESENT | SECURITY_IDENTIFICATION, nullptr);
            if (pipe_ == INVALID_HANDLE_VALUE)
                return false;
            ULONG server = 0;
            if (!GetNamedPipeServerProcessId(pipe_, &server) || server != pid_) {
                Reset();
                return false;
            }
        }
        return true;
    }
    bool Send(const std::string& cmd)
    {
        DWORD n = 0;
        auto line = cmd + "\n";
        if (pipe_ != INVALID_HANDLE_VALUE && WriteFile(pipe_, line.data(), DWORD(line.size()), &n, nullptr) && n == line.size())
            return true;
        Reset();
        return false;
    }
public:
    ~AirOutputClient() { Reset(); }
    void Command(const std::wstring& cmd)
    {
        std::lock_guard guard(lock_);
        if (pipe_ != INVALID_HANDLE_VALUE)
            Send(WideToUtf8(cmd));
    }
    void Read(std::vector<AudioOutput>& outputs, std::vector<AudioApp>& apps)
    {
        std::lock_guard guard(lock_);
        if (!AirEnabled()) { Reset(); return; }
        if (!Connect() || !Send("list"))
            return;
        std::string text;
        for (int i = 0; i < 25 && !text.ends_with('\n'); ++i) {
            DWORD available = 0;
            if (!PeekNamedPipe(pipe_, nullptr, 0, nullptr, &available, nullptr))
                break;
            if (!available) { Sleep(4); continue; }
            char buffer[8192];
            DWORD n = 0;
            if (!ReadFile(pipe_, buffer, sizeof(buffer), &n, nullptr) || !n)
                break;
            text.append(buffer, n);
        }
        if (!text.ends_with('\n'))
            return;
        text.pop_back();
        std::wistringstream rows(Utf8ToWide(text));
        std::wstring line;
        size_t index = 0;
        while (std::getline(rows, line, L'|')) {
            std::wistringstream fields(line);
            std::wstring id, active, name, state, level, muted, delay;
            if (!std::getline(fields, id, L'\t') || !std::getline(fields, active, L'\t') ||
                !std::getline(fields, name, L'\t') || !std::getline(fields, state, L'\t'))
                continue;
            if (active == L"1")
                for (auto& out : outputs)
                    out.isDefault = false;
            outputs.insert(outputs.begin() + index++, AudioOutput{L"air:" + (active == L"2" ? L"wait" : id), name, state, AudioOutput::Speakers, active == L"1"});
            if (std::getline(fields, level, L'\t') && std::getline(fields, muted, L'\t')) {
                AudioApp app;
                app.key = L"#air";
                std::getline(fields, delay);
                app.name = delay;
                app.active = true;
                app.volume = std::clamp(_wtoi(level.c_str()), 0, 100);
                app.muted = muted == L"1";
                apps.insert(apps.begin(), std::move(app));
            }
        }
    }
};
inline AirOutputClient& AirClient()
{
    static AirOutputClient client;
    return client;
}
}
