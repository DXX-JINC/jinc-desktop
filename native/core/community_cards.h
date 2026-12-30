#pragma once
#include "settings.h"
#include <windows.h>
#include <string>
namespace jinc {
// Only the desktop renders text. Data never supplies window commands, URLs or process paths.
inline std::wstring CommunityCard(const wchar_t* channel)
{
    auto path = StorageDirectory(L"Plugins", L"PluginCenter") + L"\\Community\\" + channel + L".txt";
    HANDLE h = CreateFileW(path.c_str(), GENERIC_READ, FILE_SHARE_READ|FILE_SHARE_WRITE|FILE_SHARE_DELETE,
        nullptr, OPEN_EXISTING, FILE_FLAG_OPEN_REPARSE_POINT, nullptr);
    if (h == INVALID_HANDLE_VALUE) return {};
    wchar_t buf[161]{};
    DWORD bytes{};
    bool ok = ReadFile(h, buf, sizeof(buf), &bytes, nullptr) != 0;
    CloseHandle(h);
    if (!ok || !bytes || bytes % 2 || bytes >= sizeof(buf)) return {};
    std::wstring text(buf, bytes / 2);
    for (auto ch : text) if (ch < 32 || (ch>=0x202a && ch<=0x202e)) return {};
    SYSTEMTIME now{};
    GetLocalTime(&now);
    wchar_t time[16]{};
    swprintf_s(time,L"%02d:%02d",now.wHour,now.wMinute);
    for (auto i=text.find(L"{time}");i!=std::wstring::npos;i=text.find(L"{time}")) text.replace(i,6,time);
    return text;
}
}
