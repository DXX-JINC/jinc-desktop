#pragma once
#include <windows.h>
#include <string_view>

namespace jinc {
inline bool IsChatDesktopPath(std::wstring_view path)
{
    const auto leaf = path.substr(path.find_last_of(L"\\/") + 1);
    return CompareStringOrdinal(leaf.data(), int(leaf.size()), L"ChatGPT.exe", 11, TRUE) == CSTR_EQUAL ||
           CompareStringOrdinal(leaf.data(), int(leaf.size()), L"Codex.exe", 9, TRUE) == CSTR_EQUAL;
}
bool IsChatDesktopWindow(HWND hwnd);
}
