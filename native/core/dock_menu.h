#pragma once
#include "bar.h"
#include "localization.h"
#include "ui/glass_menu.h"

namespace jinc::dock {

inline bool HasItemMenu(const std::wstring& key)
{
    return key == kRecycleKey || (!key.empty() && !IsEntry(key));
}

enum BinCommand { OpenBin = 1, EmptyBin };

inline std::vector<MenuEntry> BinEntries(bool busy)
{
    return {{Tr(L"Open Recycle Bin"), OpenBin}, {Tr(L"Empty Recycle Bin"), EmptyBin, false, busy}};
}

template<class Open, class ConfirmEmpty>
void DispatchBin(int id, Open open, ConfirmEmpty confirmEmpty)
{
    if (id == OpenBin)
        open();
    else if (id == EmptyBin)
        confirmEmpty();
}

inline UINT NearInterval(bool active, bool moving, bool close, UINT fast, UINT idle)
{
    if (active || (moving && close))
        return fast;
    return moving || close ? idle : idle * 2;
}

} // namespace jinc::dock
