#pragma once
#include <cstdint>

namespace jinc {
// Shared by host and popup timers on the UI thread. Explicit changes always win.
struct StatusPoll {
    std::uint64_t next = 0;
    std::uint64_t panelUntil = 0;

    bool Request(std::uint64_t now, bool periodic, bool panel = false)
    {
        // Give the 1.5s control-center timer priority. A delayed/closed panel
        // stops renewing this lease, so the 3s host timer resumes on its own.
        if (panel)
            panelUntil = now + 1800;
        if (periodic && (now < next || (!panel && now < panelUntil)))
            return false;
        next = now + 1200;
        return true;
    }
};
}
