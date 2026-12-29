#include "dock_menu.h"
#include <cstdio>
using namespace jinc;
int main()
{
    SetLanguage(L"en");
    if (!dock::HasItemMenu(kRecycleKey) || !dock::HasItemMenu(L"application") ||
        dock::HasItemMenu(kStacksKey) || dock::HasItemMenu(kStartKey) || dock::HasItemMenu(L"")) return 1;
    const auto menu = dock::BinEntries(false);
    if (menu.size() != 2 || menu[0].text != L"Open Recycle Bin" || menu[1].text != L"Empty Recycle Bin" ||
        menu[0].disabled || menu[1].disabled || !dock::BinEntries(true)[1].disabled) return 2;
    int opened = 0, requested = 0;
    auto pick = [&](int id) { dock::DispatchBin(id, [&] { ++opened; }, [&] { ++requested; }); };
    pick(0);
    pick(-1);
    if (opened || requested) return 3;
    pick(menu[0].id);
    if (opened != 1 || requested) return 4;
    pick(menu[1].id);
    if (opened != 1 || requested != 1) return 5;
    if (dock::NearInterval(false,false,false,16,80) != 160 || dock::NearInterval(false,true,true,16,80) != 16 ||
        dock::NearInterval(true,false,true,16,80) != 16 || dock::NearInterval(false,false,true,16,80) != 80) return 6;
    puts("PASS Dock recycle menu routing, open, cancel, mock confirmation, busy state and hover intervals");
}