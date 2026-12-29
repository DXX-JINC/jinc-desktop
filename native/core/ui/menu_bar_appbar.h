// Shared Win32 AppBar strip registration, positioning, and removal for Bar and MenuBar.
#pragma once

#include "bar_edge.h"
#include "shell/shell_taskbar.h"

#include <shellapi.h>
#include <windows.h>

#include <algorithm>
#include <map>
#include <memory>
#include <utility>

namespace jinc {

inline bool ConfirmAppBarRemoval(bool delivered, UINT_PTR out, HWND currentTray, DWORD currentPid, HWND regTray, DWORD regPid)
{
    if (delivered && out != 0)
        return true;
    return currentTray != nullptr && currentPid != 0 && ((regTray != nullptr && currentTray != regTray) || (regPid != 0 && currentPid != regPid));
}

struct AppBarReserveResult {
    bool ok = false;
    bool changed = false;
    bool exact = false;
    RECT want{};
};

class PhysicalAppBarStrip {
public:
    static constexpr int kMaxRemoveRetries = 10;

    bool Registered() const { return registered_; }
    bool RemovePending() const { return removePending_; }
    bool Active() const { return registered_ || removePending_ || everAttempted_; }
    int ReservedOn(HMONITOR monitor, BarEdge edge) const { return registered_ && monitor_ == monitor && edge_ == edge ? reserved_ : 0; }
    int Reserved() const { return reserved_; }
    RECT Rect() const { return rect_; }

    void MarkNeedsReRegister()
    {
        needsReRegister_ = true;
        want_ = RECT{};
    }

    void InvalidatePos() { want_ = RECT{}; }

    void ArmRemove()
    {
        removePending_ = true;
        removeRetries_ = 0;
    }

    bool NeedsRefresh() const
    {
        if (!registered_ || needsReRegister_)
            return true;
        HWND tray = nullptr;
        DWORD pid = 0;
        QueryShell(tray, pid);
        return tray != nullptr && (tray != shellTray_ || pid != shellPid_);
    }

    // Releases any registration; schedules retryTimer while removal is unconfirmed unless force is set.
    // Returns true when an active registration was cleared.
    bool Release(HWND hwnd, UINT_PTR retryTimer, UINT retryMs, bool force = false)
    {
        const bool wasActive = registered_ || removePending_;
        if (!hwnd || !Active()) {
            needsReRegister_ = false;
            removeRetries_ = 0;
            shellTray_ = nullptr;
            shellPid_ = 0;
            if (hwnd && retryTimer)
                KillTimer(hwnd, retryTimer);
            return false;
        }
        HWND currentTray = nullptr;
        DWORD currentPid = 0;
        QueryShell(currentTray, currentPid);
        APPBARDATA abd{sizeof(abd)};
        abd.hWnd = hwnd;
        UINT_PTR out = 0;
        const bool delivered = TryAppBarMessage(ABM_REMOVE, abd, out);
        reserved_ = 0;
        monitor_ = nullptr;
        rect_ = RECT{};
        want_ = RECT{};
        const bool confirmed = force || ConfirmAppBarRemoval(delivered, out, currentTray, currentPid, shellTray_, shellPid_);
        if (!confirmed) {
            ++removeRetries_;
            if (registered_ || removeRetries_ < kMaxRemoveRetries) {
                removePending_ = true;
                if (retryTimer)
                    SetTimer(hwnd, retryTimer, retryMs, nullptr);
                return false;
            }
        }
        registered_ = false;
        removePending_ = false;
        needsReRegister_ = false;
        everAttempted_ = false;
        removeRetries_ = 0;
        shellTray_ = nullptr;
        shellPid_ = 0;
        if (retryTimer)
            KillTimer(hwnd, retryTimer);
        return wasActive;
    }

    // Registers (or re-registers) and reserves `reserve` px along `edge` of `monitor` (`bounds`).
    AppBarReserveResult Reserve(HWND hwnd, UINT callbackMsg, UINT_PTR retryTimer, HMONITOR monitor, BarEdge edge, RECT bounds, int reserve, bool reRegister)
    {
        AppBarReserveResult res;
        if (!hwnd || !monitor || reserve <= 0)
            return res;
        if (retryTimer)
            KillTimer(hwnd, retryTimer);
        removePending_ = false;
        removeRetries_ = 0;
        HWND currentTray = nullptr;
        DWORD currentPid = 0;
        QueryShell(currentTray, currentPid);
        const bool sameConfirmedShell = registered_ && shellTray_ != nullptr && currentTray == shellTray_ && currentPid != 0 && currentPid == shellPid_;
        if (!EnsureRegistered(hwnd, callbackMsg, currentTray, currentPid, sameConfirmedShell, reRegister))
            return res;
        const EdgeFrame frame{edge, bounds};
        res.want = frame.ToArea(RECT{0, LONG(frame.Across()) - reserve, LONG(frame.Along()), LONG(frame.Across())});
        if (sameConfirmedShell && !reRegister && monitor_ == monitor && edge_ == edge && EqualRect(&want_, &res.want)) {
            res.ok = true;
            res.exact = true;
            return res;
        }
        APPBARDATA abd{sizeof(abd)};
        abd.hWnd = hwnd;
        constexpr UINT kAppBarEdge[] = {ABE_BOTTOM, ABE_TOP, ABE_LEFT, ABE_RIGHT}; // in BarEdge's order
        abd.uEdge = kAppBarEdge[int(edge)];
        abd.rc = res.want;
        UINT_PTR out = 0;
        if (!TryAppBarMessage(ABM_QUERYPOS, abd, out)) {
            needsReRegister_ = true;
            return res;
        }
        RECT rc = frame.FromArea(abd.rc);
        rc.top = rc.bottom - reserve;
        abd.rc = frame.ToArea(rc);
        if (!TryAppBarMessage(ABM_SETPOS, abd, out)) {
            needsReRegister_ = true;
            return res;
        }
        const RECT granted = frame.FromArea(abd.rc);
        res.exact = EqualRect(&abd.rc, &res.want) != FALSE;
        res.changed = monitor_ != monitor || edge_ != edge || !EqualRect(&rect_, &abd.rc);
        res.ok = true;
        rect_ = abd.rc;
        // Leave want_ empty when clipped so the next relayout reclaims the full edge once Explorer releases it.
        want_ = res.exact ? res.want : RECT{};
        reserved_ = int(std::max(0L, granted.bottom - granted.top));
        monitor_ = monitor;
        edge_ = edge;
        return res;
    }

private:
    static void QueryShell(HWND& tray, DWORD& pid)
    {
        tray = ShellTaskbar();
        pid = 0;
        if (tray)
            GetWindowThreadProcessId(tray, &pid);
    }

    bool EnsureRegistered(HWND hwnd, UINT callbackMsg, HWND currentTray, DWORD currentPid, bool sameConfirmedShell, bool reRegister)
    {
        if (sameConfirmedShell && !reRegister && !needsReRegister_)
            return true;
        APPBARDATA abd{sizeof(abd)};
        abd.hWnd = hwnd;
        UINT_PTR out = 0;
        auto tryNew = [&] {
            abd.uCallbackMessage = callbackMsg;
            out = 0;
            return TryAppBarMessage(ABM_NEW, abd, out);
        };
        everAttempted_ = true;
        if (!tryNew()) {
            needsReRegister_ = true;
            return false;
        }
        if (out == 0 && !sameConfirmedShell && currentTray != nullptr) {
            UINT_PTR removeOut = 0;
            TryAppBarMessage(ABM_REMOVE, abd, removeOut);
            if (!tryNew()) {
                needsReRegister_ = true;
                return false;
            }
        }
        if (out != 0) {
            registered_ = true;
            needsReRegister_ = false;
            shellTray_ = currentTray;
            shellPid_ = currentPid;
            rect_ = RECT{};
            want_ = RECT{};
            return true;
        }
        if (sameConfirmedShell) {
            needsReRegister_ = false;
            return true;
        }
        registered_ = false;
        shellTray_ = nullptr;
        shellPid_ = 0;
        needsReRegister_ = true;
        return false;
    }

    bool registered_ = false;
    bool needsReRegister_ = false;
    bool removePending_ = false;
    bool everAttempted_ = false;
    int removeRetries_ = 0;
    HWND shellTray_ = nullptr;
    DWORD shellPid_ = 0;
    int reserved_ = 0;
    HMONITOR monitor_ = nullptr;
    BarEdge edge_ = BarEdge::Bottom;
    RECT rect_{};
    RECT want_{};
};


// A hidden, non-interactive AppBar is shared by all jinc surfaces on a monitor edge.
// Requests are physical-pixel depths measured from that edge. Windows stacks distinct
// AppBars, so registering the visual surfaces separately erroneously adds their heights.
inline int SharedEdgeDepth(int a, int b) { return std::max(std::max(0,a),std::max(0,b)); }

class SharedAppBarEdge {
public:
    struct Request { int depth; UINT notice; };
    HMONITOR monitor{};
    BarEdge edge{};
    RECT bounds{};
    HWND hwnd{};
    PhysicalAppBarStrip physical;
    std::map<HWND,Request> clients;
    static constexpr UINT kNotice = WM_APP + 0x311;
    static constexpr UINT_PTR kRetry = 1;

    int Depth() const {
        int result=0;
        for (const auto& [client,req]:clients) result=SharedEdgeDepth(result,req.depth);
        return result;
    }

    bool EnsureWindow() {
        if (hwnd && IsWindow(hwnd)) return true;
        const HINSTANCE inst=GetModuleHandleW(nullptr);
        static const wchar_t* name=L"Jinc.SharedEdgeReservation";
        static const bool registered=[&] {
            WNDCLASSW wc{}; wc.lpfnWndProc=WindowProc; wc.hInstance=inst; wc.lpszClassName=name;
            return RegisterClassW(&wc)!=0 || GetLastError()==ERROR_CLASS_ALREADY_EXISTS;
        }();
        if (!registered) return false;
        hwnd=CreateWindowExW(WS_EX_TOOLWINDOW|WS_EX_NOACTIVATE,name,L"",WS_POPUP,
                            bounds.left,bounds.top,1,1,nullptr,nullptr,inst,this);
        return hwnd!=nullptr;
    }

    AppBarReserveResult Refresh(bool reregister=false) {
        if (clients.empty() || !EnsureWindow()) return {};
        const auto result=physical.Reserve(hwnd,kNotice,kRetry,monitor,edge,bounds,Depth(),reregister);
        if (result.ok && result.changed) {
            const RECT r=physical.Rect();
            SetWindowPos(hwnd,nullptr,r.left,r.top,r.right-r.left,r.bottom-r.top,
                         SWP_NOACTIVATE|SWP_NOZORDER|SWP_NOOWNERZORDER);
        }
        return result;
    }

    bool Release(bool force) {
        if (!clients.empty()) { Refresh(); return false; }
        if (!hwnd) return false;
        const bool cleared=physical.Release(hwnd,kRetry,500,force);
        if (!physical.Active()) {
            DestroyWindow(hwnd);
            hwnd=nullptr;
        }
        return cleared;
    }

    static LRESULT CALLBACK WindowProc(HWND w, UINT m, WPARAM wp, LPARAM lp) {
        auto* self=reinterpret_cast<SharedAppBarEdge*>(GetWindowLongPtrW(w,GWLP_USERDATA));
        if (m==WM_NCCREATE) {
            self=static_cast<SharedAppBarEdge*>(reinterpret_cast<CREATESTRUCTW*>(lp)->lpCreateParams);
            SetWindowLongPtrW(w,GWLP_USERDATA,reinterpret_cast<LONG_PTR>(self));
        }
        if (self && m==kNotice) {
            if (wp==ABN_POSCHANGED) self->physical.InvalidatePos();
            // Deliver on the UI message queue, outside the shell API call.
            for (const auto& [client,req]:self->clients)
                if (IsWindow(client)) PostMessageW(client,req.notice,wp,lp);
            return 0;
        }
        if (self && m==WM_TIMER && wp==kRetry) {
            if (self->clients.empty()) self->Release(false);
            else self->Refresh();
            return 0;
        }
        if (m==WM_NCDESTROY) SetWindowLongPtrW(w,GWLP_USERDATA,0);
        return DefWindowProcW(w,m,wp,lp);
    }
};

// All callers live on the shell UI thread. Entries have stable addresses for
// window callbacks; an empty group releases and destroys its hidden HWND.
inline std::map<std::pair<HMONITOR,BarEdge>,std::unique_ptr<SharedAppBarEdge>>& SharedAppBarEdges() {
    static auto* groups=new std::map<std::pair<HMONITOR,BarEdge>,std::unique_ptr<SharedAppBarEdge>>();
    return *groups;
}
inline SharedAppBarEdge* FindSharedAppBarEdge(HMONITOR monitor,BarEdge edge) {
    auto& groups=SharedAppBarEdges();
    auto it=groups.find({monitor,edge});
    return it==groups.end()?nullptr:it->second.get();
}

class AppBarStrip {
public:
    AppBarStrip()=default;
    AppBarStrip(const AppBarStrip&)=delete;
    AppBarStrip& operator=(const AppBarStrip&)=delete;
    ~AppBarStrip() { Release(client_,0,0,true); }
    bool Registered() const { return group_ && group_->physical.Registered(); }
    bool RemovePending() const { return false; } // the shared HWND owns removal retries
    bool Active() const { return group_!=nullptr; }
    int ReservedOn(HMONITOR monitor, BarEdge edge) const {
        const auto* group=FindSharedAppBarEdge(monitor,edge);
        return group && !group->clients.empty() ? group->physical.Reserved() : 0;
    }
    int Reserved() const { return group_ ? group_->physical.Reserved() : 0; }
    RECT Rect() const { return group_ ? group_->physical.Rect() : RECT{}; }
    void MarkNeedsReRegister() { if (group_) group_->physical.MarkNeedsReRegister(); }
    void InvalidatePos() {} // the shared window invalidates once on ABN_POSCHANGED
    void ArmRemove() {} // late notices to a detached client do not own an AppBar
    bool NeedsRefresh() const { return !group_ || group_->physical.NeedsRefresh(); }
    bool Release(HWND, UINT_PTR, UINT, bool force=false) {
        if (!group_) return false;
        auto* old=group_;
        old->clients.erase(client_);
        group_=nullptr; client_=nullptr;
        old->Release(force);
        return true;
    }
    AppBarReserveResult Reserve(HWND client, UINT callbackMsg, UINT_PTR, HMONITOR monitor,
                                BarEdge edge, RECT bounds, int depth, bool reregister) {
        if (!client || !monitor || depth<=0) return {};
        if (group_ && (group_->monitor!=monitor || group_->edge!=edge || client_!=client))
            Release(client_,0,0,false);
        auto& slot=SharedAppBarEdges()[{monitor,edge}];
        if (!slot) {
            slot=std::make_unique<SharedAppBarEdge>();
            slot->monitor=monitor; slot->edge=edge;
        }
        group_=slot.get(); client_=client;
        // Always use physical monitor bounds (the menu used to send its window rect).
        MONITORINFO mi{sizeof(mi)};
        group_->bounds=GetMonitorInfoW(monitor,&mi)?mi.rcMonitor:bounds;
        group_->clients[client]={depth,callbackMsg};
        return group_->Refresh(reregister);
    }
private:
    SharedAppBarEdge* group_=nullptr;
    HWND client_=nullptr;
};

} // namespace jinc
