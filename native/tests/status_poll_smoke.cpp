#ifdef NDEBUG
#undef NDEBUG
#endif
#include "shell/system_chrome.h"
#include "shell/taskbar_visibility.h"
#include "status_poll.h"
#include <cassert>
#include <cstdio>

int main()
{
    using namespace jinc;
    ShellEnforcePolicy shell;
    assert(!shell.CanEnforce(100, 0));
    assert(!shell.CanEnforce(100, 1));
    assert(shell.CanEnforce(3100, 1));
    assert(shell.RecordAutoHideApply(false, 3100) == 6000);
    assert(!shell.CanEnforce(4000, 1));
    shell.OnShellRestart(4000, 2);
    assert(!shell.CanEnforce(6999, 2));
    assert(shell.CanEnforce(7000, 2));
    assert(shell.failures == 0);
    shell.RecordAutoHideApply(false, 7000);
    assert(!shell.CanEnforce(7100, 3));
    assert(shell.CanEnforce(10100, 3));
    TaskbarReshowGuard guard;
    for (int i = 0; i < 7; ++i)
        assert(!guard.Record(100 + i));
    assert(guard.Record(107) && guard.ShouldBackOff(5106));
    assert(!guard.ShouldBackOff(5107));
    guard.Reset();
    assert(!guard.ShouldBackOff(108));
    TaskbarVisibility state;
    assert(!state.ShouldHide());
    state.hidden = true;
    assert(state.ShouldHide());
    ++state.reveals;
    assert(!state.ShouldHide());
    --state.reveals;
    assert(state.ShouldHide());
    state.stopping = true;
    assert(!state.ShouldHide());

    for (int offset = 0; offset < 3000; offset += 10) {
        StatusPoll poll;
        int accepted = 0, total = 0, last = -1;
        for (int t = 0; t < 60000; t += 10) {
            auto tick = [&](bool panel) {
                ++total;
                if (poll.Request(t, true, panel)) {
                    if (last >= 0)
                        assert(t - last >= 1200 && t - last <= 1500);
                    ++accepted;
                    last = t;
                }
            };
            if (t % 1500 == 0) tick(true);
            if (t % 3000 == offset) tick(false);
        }
        assert(total == 60 && accepted == 40);
    }
    StatusPoll poll;
    assert(poll.Request(0, true));
    assert(!poll.Request(1199, true));
    assert(poll.Request(1200, true));
    assert(poll.Request(1200, false));
    assert(poll.Request(1201, false));
    assert(!poll.Request(2400, true));
    assert(poll.Request(2401, true));
    assert(poll.Request(6000, true, true));
    assert(!poll.Request(7799, true));
    assert(poll.Request(7800, true));
    puts("PASS shell restart, conflict, reveal, exit, forced updates; 300 schedules: 60 -> 40 periodic requests/min");
}
