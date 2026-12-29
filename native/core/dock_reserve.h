#pragma once
#include "bar_edge.h"

namespace jinc {
inline bool ReserveDockStrip(std::wstring_view mode, bool keepRoom)
{
    return keepRoom && (mode == L"fullscreen" || mode == L"never");
}

// A manually stretched window can reach across the dock but leave the top menu in place.
inline bool SpansDockStrip(BarEdge edge, RECT frame, RECT monitor, RECT work)
{
    const EdgeFrame axis{edge, monitor};
    const RECT f = axis.FromArea(frame), w = axis.FromArea(work);
    return f.left <= w.left + 2 && f.right >= w.right - 2 && f.top <= w.top + 2 &&
           f.bottom >= axis.Across() - 2 && f.bottom > w.bottom + 2;
}
}
