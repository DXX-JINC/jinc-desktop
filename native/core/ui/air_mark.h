#pragma once
#include "ui/surface.h"

namespace jinc {
inline void PaintAirMark(Canvas& c, float x, float y, float size, D2D1_COLOR_F ink)
{
    const float u = size / 24.f;
    for (const float r : {6.f, 10.f})
        c.Arc(x, y - u, r * u, 142.f, 398.f, ink, 2.f * u);
    const D2D1_POINT_2F triangle[] = {{x, y}, {x + 7 * u, y + 9 * u}, {x - 7 * u, y + 9 * u}};
    c.Polygon(triangle, ink, 0.5f * u);
}
}
