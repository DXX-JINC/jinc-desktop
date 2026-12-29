#pragma once
#include <windows.h>
#include <algorithm>

namespace jinc {
// Move the visible frame inward only for edges with a live reservation.  Do not
// resize the app or constrain edges not owned by jinc (multi-monitor dragging).
inline POINT WindowShiftFromReservedEdges(RECT frame, RECT work, bool left, bool top, bool right, bool bottom)
{
    LONG dx=0,dy=0;
    if (left && frame.left<work.left && frame.right>work.left) dx=work.left-frame.left;
    else if (right && frame.right>work.right && frame.left<work.right) dx=work.right-frame.right;
    if (top && frame.top<work.top && frame.bottom>work.top) dy=work.top-frame.top;
    else if (bottom && frame.bottom>work.bottom && frame.top<work.bottom) dy=work.bottom-frame.bottom;
    return {dx,dy};
}
}
