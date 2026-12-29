#include "shell/app_registration.h"

#include <windows.h>

namespace jinc {

bool IsRegisteredApplication(const std::wstring& directory)
{
    wchar_t value[32768]{};
    for (const auto key : {L"Software\\jinc\u684c\u9762", L"Software\\FengJin\u684c\u9762"}) {
        DWORD bytes = sizeof(value);
        if (RegGetValueW(HKEY_CURRENT_USER, key, L"InstallDir", RRF_RT_REG_SZ, nullptr, value, &bytes) == ERROR_SUCCESS &&
            _wcsicmp(value, directory.c_str()) == 0)
            return true;
    }
    return false;
}

} // namespace jinc
