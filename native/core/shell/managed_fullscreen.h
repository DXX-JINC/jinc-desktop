#pragma once
// Reversible jinc window fitting. No foreign window style, process injection or keyboard emulation.
#include <windows.h>
#include <algorithm>
#include <cstdlib>
#include <dwmapi.h>
#include <map>
#include "shell/displays.h"
#include "shell/games.h"
namespace jinc {
struct ManagedFullscreenRecord { WINDOWPLACEMENT previous{}; RECT target{}; DWORD pid=0, tid=0; ULONGLONG started=0; };
inline std::map<HWND, ManagedFullscreenRecord> managedFullscreenWindows;
inline bool SameManagedWindow(HWND w, const ManagedFullscreenRecord& r) {
    DWORD pid=0; return IsWindow(w) && GetWindowThreadProcessId(w,&pid)==r.tid && pid==r.pid;
}
inline bool ManagedFullscreenWindow(HWND w) {
    if (!w) return false;
    w=GetAncestor(w,GA_ROOT);
    auto it=managedFullscreenWindows.find(w);
    if (it==managedFullscreenWindows.end()) return false;
    if (!SameManagedWindow(w,it->second)) { managedFullscreenWindows.erase(it); return false; }
    if (IsIconic(w)) return false;
    RECT r{}; const auto& m=it->second;
    if (GetTickCount64()-m.started<1500) return true;
    if (!GetWindowRect(w,&r) || std::abs(r.left-m.target.left)>12 || std::abs(r.top-m.target.top)>12 ||
        std::abs(r.right-m.target.right)>12 || std::abs(r.bottom-m.target.bottom)>12 || IsZoomed(w)) {
        managedFullscreenWindows.erase(it); return false;
    }
    return true;
}
inline bool EligibleManagedFullscreen(HWND w) {
    if (!w || !IsWindow(w) || IsIconic(w) || !IsWindowVisible(w) || IsCloakedWindow(w) || IsShellChromeWindow(w) || IsGameWindow(w) || IsHungAppWindow(w)) return false;
    DWORD pid=0; GetWindowThreadProcessId(w,&pid);
    const LONG_PTR style=GetWindowLongPtrW(w,GWL_STYLE), ex=GetWindowLongPtrW(w,GWL_EXSTYLE);
    return pid && pid!=GetCurrentProcessId() && !(style&WS_CHILD) && !(ex&(WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE)) &&
           (style&(WS_THICKFRAME|WS_MAXIMIZEBOX));
}
inline RECT ManagedFullscreenTarget(RECT screen, RECT work, LONG topDockBottom) {
    work.top=std::clamp(topDockBottom, screen.top, screen.bottom-1);
    return work;
}
inline bool ToggleManagedFullscreen(HWND w, RECT target) {
    if (!w) return false;
    w=GetAncestor(w,GA_ROOT);
    if (ManagedFullscreenWindow(w)) {
        auto it=managedFullscreenWindows.find(w); auto p=it->second.previous;
        p.flags|=WPF_ASYNCWINDOWPLACEMENT;
        if (!SetWindowPlacement(w,&p)) return false;
        managedFullscreenWindows.erase(it); return true;
    }
    if (!EligibleManagedFullscreen(w) || target.right<=target.left || target.bottom<=target.top) return false;
    ManagedFullscreenRecord r; r.previous.length=sizeof(r.previous);
    if (!GetWindowPlacement(w,&r.previous)) return false;
    // Fit the visible frame, accounting for invisible DWM resize borders.
    RECT raw{}, ext{};
    if (GetWindowRect(w,&raw) && SUCCEEDED(DwmGetWindowAttribute(w,DWMWA_EXTENDED_FRAME_BOUNDS,&ext,sizeof(ext)))) {
        target.left-=std::clamp(ext.left-raw.left,0L,24L); target.top-=std::clamp(ext.top-raw.top,0L,24L);
        target.right+=std::clamp(raw.right-ext.right,0L,24L); target.bottom+=std::clamp(raw.bottom-ext.bottom,0L,24L);
    }
    r.tid=GetWindowThreadProcessId(w,&r.pid); r.target=target; r.started=GetTickCount64();
    if (IsZoomed(w)) ShowWindowAsync(w,SW_RESTORE);
    if (!SetWindowPos(w,nullptr,target.left,target.top,target.right-target.left,target.bottom-target.top,SWP_NOZORDER|SWP_NOOWNERZORDER|SWP_NOACTIVATE|SWP_ASYNCWINDOWPOS)) {
        r.previous.flags|=WPF_ASYNCWINDOWPLACEMENT; SetWindowPlacement(w,&r.previous); return false;
    }
    managedFullscreenWindows[w]=r; return true;
}
inline void RestoreManagedFullscreenWindows() {
    for (auto& [w,r]: managedFullscreenWindows) if (SameManagedWindow(w,r)) {
        RECT current{};
        if (GetWindowRect(w,&current) && (EqualRect(&current,&r.target) || IsIconic(w))) {
            r.previous.flags|=WPF_ASYNCWINDOWPLACEMENT; SetWindowPlacement(w,&r.previous);
        }
    }
    managedFullscreenWindows.clear();
}
}
