#include "shell/air_output.h"
#include <iostream>
namespace jinc {
std::wstring DataDirectory() { auto path = ModulePath(); return path.substr(0, path.find_last_of(L"\\/")); }
}
int main()
{
    using namespace jinc;
    std::vector<AudioOutput> out;
    std::vector<AudioApp> apps;
    auto poll = [&] {
        out.clear();
        apps.clear();
        AirClient().Read(out, apps);
    };
    for (int n=0; n<80; ++n) {
        poll();
        if (!apps.empty() && std::ranges::any_of(out, [](const auto& device) { return device.adapter.ends_with(L"2/2"); })) break;
        Sleep(400);
    }
    if (apps.empty() || out.empty()) {
        std::cout << "No devices. Rows: " << out.size() << std::endl;
        if (!out.empty()) std::cout << WideToUtf8(out.front().adapter) << std::endl;
        return 1;
    }
    std::cout << "Receivers: " << out.size() << std::endl;
    for (auto& o : out) std::cout << WideToUtf8(o.adapter) << std::endl;
    AirClient().Command(L"gain:19");
    AirClient().Command(L"mute");
    AirClient().Command(L"delay:realtime");
    poll();
    if (apps.empty() || !apps.front().muted || apps.front().volume != 19 || !apps.front().name.ends_with(L"realtime")) return 2;
    AirClient().Command(L"unmute");
    AirClient().Command(L"stop");
    poll();
    if (apps.empty() || apps.front().muted) return 3;
    std::cout << "PASS gain/mute/delay/stop" << std::endl;
}
