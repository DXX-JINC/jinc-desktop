#pragma once
#include <windows.h>

namespace jinc {
// All bounds are in screen pixels. Invisible resize borders do not count.
inline bool MenuStripOccupied(const RECT& frame, const RECT& screen, const RECT& strip, bool maximized)
{
    if (frame.right <= frame.left || frame.bottom <= frame.top || frame.left >= strip.right ||
        frame.right <= strip.left || frame.top >= strip.bottom || frame.bottom <= strip.top)
        return false;
    const bool tall = frame.bottom - frame.top >= (screen.bottom - screen.top) * 3 / 4;
    const bool wide = frame.right - frame.left >= (screen.right - screen.left) / 2;
    return maximized || (tall && wide);
}

inline bool MenuSummonRequested(bool atEdge, bool control, bool shift)
{
    (void)control;
    return atEdge && !shift; // Ctrl+Shift still belongs to the Dock.
}
}
