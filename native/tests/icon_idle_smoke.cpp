#include "shell/task_model.h"
#include "ui/widget_refresh_policy.h"
#include <atomic>
#include <chrono>
#include <cstdio>
#include <thread>
#include <unordered_set>
using namespace jinc;
int main()
{
    MediaSnapshot first{};
    if (!PlaybackNeedsPaint(nullptr, first) || PlaybackNeedsPaint(&first, first)) return 10;
    first.active=true;
    first.state=MediaPlaybackState::Paused;
    if (PlaybackNeedsPaint(&first, first)) return 11;
    auto next=first;
    next.timeline.anchorPosUs=23000000;
    if(!PlaybackNeedsPaint(&first,next)) return 12;
    next=first;
    next.artworkVersion=1;
    if(!PlaybackNeedsPaint(&first,next)) return 13;
    next=first;
    next.artist=L"changed";
    if(!PlaybackNeedsPaint(&first,next)) return 14;
    next=first;
    next.active=false;
    if(!PlaybackNeedsPaint(&first,next)) return 15;
    first.state=MediaPlaybackState::Playing;
    if(!PlaybackNeedsPaint(&first,first)) return 16;
    puts("PASS playing, paused, seek, artwork, artist, inactive");
    std::atomic<int> loads{};
    detail::TaskIconWorker cache(nullptr, 0, [&](const detail::TaskIconSource&, int px, IconImage& image, bool&) {
        ++loads;
        image = IconImage(px, px, std::vector<uint8_t>(size_t(px)*px*4, 255));
        return true;
    });
    detail::TaskIconSource src{};
    src.exePath = L"D:\\JincTest\\app.exe";
    std::vector<std::wstring> keys;
    for (int i = 0; i < 64; ++i) keys.push_back(L"test-" + std::to_wstring(i));
    std::unordered_set<std::wstring> live(keys.begin(), keys.end());
    cache.SyncLiveKeys(live);
    auto read = [&](const std::wstring& key, int size) {
        for (int n=0; n<2000; ++n) {
            auto image=cache.GetOrRequest(key,size,src);
            if (!image.Empty()) return image;
            Sleep(1);
        }
        return IconImage{};
    };
    for (int px : {32, 48, 64}) {
        for (const auto& key : keys) cache.GetOrRequest(key,px,src);
        for (const auto& key : keys) if (read(key,px).width!=px) return 1;
    }
    std::weak_ptr<const std::vector<uint8_t>> old=read(keys.front(),64).pixels;
    for (int run=0; run<3; ++run) {
        auto start=std::chrono::steady_clock::now();
        for (int pass=0;pass<300;++pass)
            for(const auto& key:keys) if(cache.GetOrRequest(key,64,src).width!=64) return 2;
        auto elapsed=std::chrono::duration<double,std::milli>(std::chrono::steady_clock::now()-start);
        std::printf("19200 hits: %.3f ms, loads=%d\n",elapsed.count(),loads.load());
    }
    if (loads!=192) return 3;
    live.erase(keys.front());
    cache.SyncLiveKeys(live);
    if (!old.expired()) return 4;
    cache.SyncLiveKeys({keys[1]});
    auto current=read(keys[1],64);
    src.exePath=L"D:\\JincTest\\changed.exe";
    for (int n=0; n<1000 && current.pixels==read(keys[1],64).pixels; ++n) Sleep(1);
    if (current.pixels==read(keys[1],64).pixels) return 5;
    for (int px=320;px<=512;px+=8) if (read(keys[1],px).width != px) return 6;
    const int before=loads.load();
    if (read(keys[1],320).width!=320 || loads.load()<=before) return 7;
    puts("PASS eviction, retired key cleanup and source refresh");
}
