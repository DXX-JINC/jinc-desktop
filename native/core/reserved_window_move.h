#pragma once
#include "reserved_window_geometry.h"
#include "shell/managed_fullscreen.h"
#include "ui/menu_bar_appbar.h"

namespace jinc {
// Multiple bar hooks receive the same move-size completion notification.
inline void KeepWindowOutsideReservedEdges(HWND window,DWORD eventTime)
{
    HWND root=GetAncestor(window,GA_ROOT);
    if (!root || !EligibleManagedFullscreen(root) || IsZoomed(root) || ManagedFullscreenWindow(root) || FillsScreen(root)) return;
    static HWND lastWindow=nullptr;
    static DWORD lastTime=0;
    if (lastWindow==root && lastTime==eventTime) return;
    lastWindow=root; lastTime=eventTime;
    HMONITOR mon=MonitorFromWindow(root,MONITOR_DEFAULTTONULL);
    MONITORINFO mi{sizeof(mi)};
    if (!mon || !GetMonitorInfoW(mon,&mi)) return;
    auto reserved=[&](BarEdge e) {
        auto* group=FindSharedAppBarEdge(mon,e);
        return group && !group->clients.empty() && group->physical.Registered() && group->physical.Reserved()>0;
    };
    const bool left=reserved(BarEdge::Left),top=reserved(BarEdge::Top),right=reserved(BarEdge::Right),bottom=reserved(BarEdge::Bottom);
    if (!left && !top && !right && !bottom) return;
    RECT raw{},frame{};
    if (!GetWindowRect(root,&raw)) return;
    if (FAILED(DwmGetWindowAttribute(root,DWMWA_EXTENDED_FRAME_BOUNDS,&frame,sizeof(frame)))) frame=raw;
    const POINT shift=WindowShiftFromReservedEdges(frame,mi.rcWork,left,top,right,bottom);
    if (shift.x || shift.y)
        SetWindowPos(root,nullptr,raw.left+shift.x,raw.top+shift.y,0,0,
                     SWP_NOSIZE|SWP_NOZORDER|SWP_NOOWNERZORDER|SWP_NOACTIVATE|SWP_ASYNCWINDOWPOS);
}
}
