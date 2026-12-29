#include "ui/menu_bar.h"
#include <cstdio>
namespace jinc { void ConfigureMenuBar(MenuBar&); }
static void Check()
{
    jinc::MenuBar bar(GetModuleHandleW(nullptr), {}, true);
    jinc::ConfigureMenuBar(bar);
    puts("configured");
    bar.SetMusic({}, false, {});
    bar.SetMusic({}, true, L"Startup music status");
    bar.SetMusic({}, false, {});
    puts("music state passed");
}
int main()
{
    SetErrorMode(SEM_NOGPFAULTERRORBOX | SEM_FAILCRITICALERRORS);
    CoInitializeEx(nullptr, COINIT_APARTMENTTHREADED);
    __try { Check(); }
    __except (GetExceptionCode() == EXCEPTION_ACCESS_VIOLATION ? EXCEPTION_EXECUTE_HANDLER : EXCEPTION_CONTINUE_SEARCH) {
        puts("FAIL: menu access violation");
        return 5;
    }
    CoUninitialize();
    puts("PASS: menu startup and shutdown");
}
