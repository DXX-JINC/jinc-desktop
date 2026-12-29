#pragma once
#include <windows.h>
#include <winrt/base.h>
#include <algorithm>
#include <functional>
#include <string>
#include <vector>

namespace jinc {
inline std::string RunBatteryProbe(const std::wstring& exe, const std::wstring& dir, const std::function<bool()>& cancelled,
                                   const std::function<bool()>& disabled)
{
    winrt::handle job{CreateJobObjectW(nullptr, nullptr)};
    JOBOBJECT_EXTENDED_LIMIT_INFORMATION limits{};
    limits.BasicLimitInformation.LimitFlags = JOB_OBJECT_LIMIT_KILL_ON_JOB_CLOSE;
    if (!job || !SetInformationJobObject(job.get(), JobObjectExtendedLimitInformation, &limits, sizeof(limits)))
        return {};
    SECURITY_ATTRIBUTES sa{sizeof(sa), nullptr, TRUE};
    winrt::handle outRead, outWrite;
    winrt::handle input{CreateFileW(L"NUL", GENERIC_READ, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr)};
    winrt::handle errors{CreateFileW(L"NUL", GENERIC_WRITE, FILE_SHARE_READ | FILE_SHARE_WRITE, &sa, OPEN_EXISTING, 0, nullptr)};
    if (!input || !errors || !CreatePipe(outRead.put(), outWrite.put(), &sa, 0))
        return {};
    // Pass only the three standard handles to the helper, not the desktop's other handles.
    SIZE_T bytes = 0;
    InitializeProcThreadAttributeList(nullptr, 2, 0, &bytes);
    if (!bytes)
        return {};
    std::vector<std::byte> storage(bytes);
    auto* list = reinterpret_cast<LPPROC_THREAD_ATTRIBUTE_LIST>(storage.data());
    if (!InitializeProcThreadAttributeList(list, 2, 0, &bytes))
        return {};
    HANDLE handles[] = {input.get(), outWrite.get(), errors.get()};
    // Bind at creation so a core crash cannot orphan a polling process.
    HANDLE jobs[] = {job.get()};
    const bool ready = UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_JOB_LIST, jobs, sizeof(jobs), nullptr, nullptr) &&
        UpdateProcThreadAttribute(list, 0, PROC_THREAD_ATTRIBUTE_HANDLE_LIST, handles, sizeof(handles), nullptr, nullptr) != FALSE;
    STARTUPINFOEXW si{};
    si.StartupInfo.cb = sizeof(si);
    si.StartupInfo.dwFlags = STARTF_USESTDHANDLES | STARTF_USESHOWWINDOW;
    si.StartupInfo.wShowWindow = SW_HIDE;
    si.StartupInfo.hStdInput = input.get();
    si.StartupInfo.hStdOutput = outWrite.get();
    si.StartupInfo.hStdError = errors.get();
    si.lpAttributeList = list;
    std::wstring command = L"\"" + exe + L"\" list --json --wait 3";
    PROCESS_INFORMATION pi{};
    const bool started = ready && !cancelled() && !disabled() && CreateProcessW(exe.c_str(), command.data(), nullptr, nullptr, TRUE,
        EXTENDED_STARTUPINFO_PRESENT | CREATE_NO_WINDOW, nullptr, dir.c_str(), &si.StartupInfo, &pi);
    DeleteProcThreadAttributeList(list);
    if (!started)
        return {};
    winrt::handle process{pi.hProcess}, thread{pi.hThread};
    outWrite.close();
    std::string output;
    const ULONGLONG deadline = GetTickCount64() + 15000;
    ULONGLONG nextCheck = 0;
    while (!cancelled() && GetTickCount64() < deadline && output.size() < 512 * 1024) {
        const auto now = GetTickCount64();
        if (now >= nextCheck) {
            if (disabled())
                break;
            nextCheck = now + 200;
        }
        DWORD available = 0;
        if (!PeekNamedPipe(outRead.get(), nullptr, 0, nullptr, &available, nullptr)) {
            DWORD code = STILL_ACTIVE;
            if (GetLastError() == ERROR_BROKEN_PIPE &&
                WaitForSingleObject(process.get(), 100) == WAIT_OBJECT_0 &&
                GetExitCodeProcess(process.get(), &code) && code == 0 && !cancelled() && !disabled())
                return output;
            break;
        }
        if (available) {
            char buffer[4096];
            DWORD read = 0;
            if (!ReadFile(outRead.get(), buffer, std::min<DWORD>(available, sizeof(buffer)), &read, nullptr))
                break;
            output.append(buffer, read);
        } else {
            // Even after process exit, drain stdout: bytes may have arrived after the peek.
            if (WaitForSingleObject(process.get(), 40) == WAIT_OBJECT_0)
                Sleep(1);
        }
    }
    // Do not leave a hung or cancelled polling child running.
    TerminateJobObject(job.get(), ERROR_CANCELLED);
    WaitForSingleObject(process.get(), 500);
    return {};
}
} // namespace jinc
