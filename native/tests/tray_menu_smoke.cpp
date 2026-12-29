#include "ui/tray_panel.h"
#include "shell/system_chrome.h"
#include "shell/tray_protocol.h"
#include "shell/tray_click.h"
#include <cstdio>
#include <windowsx.h>
using namespace jinc;
static UINT version, menus, releases, downs;
static bool invalid;
static LRESULT CALLBACK Receiver(HWND w, UINT message, WPARAM wp, LPARAM lp)
{
    if (message != WM_APP + 42)
        return DefWindowProcW(w, message, wp, lp);
    const UINT event = version >= 4 ? LOWORD(lp) : UINT(lp);
    if (version >= 4 ? HIWORD(lp) != 123 || GET_X_LPARAM(wp) != -600 || GET_Y_LPARAM(wp) != 300 : wp != 123)
        invalid = true;
    if (event == WM_RBUTTONDOWN) ++downs;
    if (event == WM_RBUTTONUP) ++releases;
    if (event == WM_CONTEXTMENU || (version < 3 && event == WM_RBUTTONUP)) ++menus;
    return 0;
}
int main()
{
    if (!KeepTrayPressOnLeave(true,true) || KeepTrayPressOnLeave(true,false) ||
        ResolveTrayRelease(L"icon:2", L"icon:2", true, WM_RBUTTONUP) != TrayRelease::Activate ||
        ResolveTrayRelease(L"icon:2", L"icon:3", true, WM_RBUTTONUP) != TrayRelease::Cancel ||
        ResolveTrayRelease(L"icon:2", L"", true, WM_RBUTTONUP) != TrayRelease::Cancel ||
        ResolveTrayRelease(L"icon:2", L"icon:2", true, WM_LBUTTONUP) != TrayRelease::Ignore ||
        ResolveTrayRelease(L"", L"icon:2", false, WM_RBUTTONUP) != TrayRelease::Ignore) return 1;
    WNDCLASSW wc{};
    wc.lpfnWndProc = Receiver;
    wc.lpszClassName = L"JincTrayTestOnly";
    wc.hInstance = GetModuleHandleW(nullptr);
    if (!RegisterClassW(&wc)) return 2;
    HWND h = CreateWindowW(wc.lpszClassName,L"",0,0,0,0,0,HWND_MESSAGE,nullptr,wc.hInstance,nullptr);
    if (!h) return 3;
    for (UINT v : {0u, 3u, 4u}) {
        version = v;
        menus = downs = releases = 0;
        for (UINT event : tray::CallbackSequence(tray::HostAction::Right, v)) {
            WPARAM wp{}; LPARAM lp{};
            tray::EncodeCallback(v,123,event,{-600,300},wp,lp);
            if (!SendNotifyMessageW(h,WM_APP+42,wp,lp)) return 4;
        }
        if (invalid || menus != 1 || downs != 1 || releases != 1) return 5;
    }
    DestroyWindow(h);
    auto hotplug = tray::KnownShellTray(L"guid:{7820AE78-23E3-4229-82C1-E41CB67D5B9C}");
    if (!hotplug || !hotplug->iconDll || wcscmp(hotplug->iconDll, L"hotplug.dll") ||
        !tray::IsShellExplorerExe(L"C:\\Windows\\explorer.exe")) return 8;
    RECT screen{0,0,1920,1080}, work{0,32,1920,1040}, original{1490,952,1910,1032};
    POINT click{280,75};
    if (!tray::ShouldMoveFollowedMenu(original,click,screen,work,true)) return 9;
    POINT moved = tray::PlaceMenu(click,420,80,work);
    RECT next{moved.x,moved.y,moved.x+420,moved.y+80};
    if (moved.x!=280 || moved.y!=75 || tray::ShouldMoveFollowedMenu(next,click,screen,work,true)) return 10;
    POINT second = tray::PlaceMenu({-50,60},420,80,{-1920,32,0,1080});
    if (second.x!=-470 || second.y!=60) return 11;
    puts("PASS hotplug GUID, bottom-right relocation, near-click and secondary monitor");
    TaskbarReshowGuard guard;
    for (int i=0;i<7;i++) if (guard.Record(100+i)) return 6;
    if (!guard.Record(107) || !guard.ShouldBackOff(108) || guard.ShouldBackOff(5107)) return 7;
    puts("PASS tray gesture, cancellation, v0/v3/v4 callback, negative coordinates, taskbar backoff");
}