#include "shell/forecast_cache.h"
#include <future>
#include <cassert>
#include <cstdio>
int main()
{
    jinc::ForecastCache cache;
    std::atomic_bool stop{false};
    std::atomic_int calls{0};
    std::promise<void> started, release;
    auto reader = [&] {
        ++calls;
        started.set_value();
        release.get_future().wait();
        return std::string("cloudy");
    };
    auto a = std::async(std::launch::async, [&] { return cache.Get(L"a", stop, reader); });
    started.get_future().wait();
    auto b = std::async(std::launch::async, [&] { return cache.Get(L"a", stop, reader); });
    std::atomic_bool cancel{true};
    assert(cache.Get(L"a", cancel, reader).empty());
    release.set_value();
    assert(a.get()=="cloudy" && b.get()=="cloudy" && calls==1);
    assert(cache.Get(L"a", stop, reader)=="cloudy" && calls==1);
    assert(cache.Get(L"b", stop, [] { return std::string{}; }).empty());
    assert(cache.Get(L"b", stop, [] { return std::string("sun"); })=="sun");
    puts("PASS weather single flight, cache hit, location change, cancellation, retry");
}
