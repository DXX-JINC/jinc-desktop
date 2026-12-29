#include "control_rows.h"
#include <cassert>
using namespace jinc;
int main()
{
    for (bool enabled : {false, true, false}) {
        int count = 0;
        auto tiles = PlaceControlRows({L"wide:stage"}, &count);
        AddAirPlayTile(tiles, enabled);
        assert(count == 1 && tiles.size() == (enabled ? 2 : 1));
        assert(tiles.back().id == L"stage" && tiles.back().cell == (enabled ? 2 : 0));
        assert(tiles.back().span == (enabled ? 2 : 4));
        if (enabled)
            assert(tiles.front().id == L"airplay" && tiles.front().cell == 0 && tiles.front().span == 2);
    }
    auto custom = PlaceControlRows({L"pair:stage,darkmode"});
    AddAirPlayTile(custom, true);
    assert(custom.size() == 2 && custom.back().id == L"darkmode");
}
