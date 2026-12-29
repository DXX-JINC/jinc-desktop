#include "shell/weather.h"
#include "shell/storage_status.h"
#include "shell/bluetooth_batteries.h"
#include "shell/folder_stacks.h"
#include <tlhelp32.h>
#include <cassert>
#include <future>
#include <cstdio>

static int threads()
{
    HANDLE snapshot = CreateToolhelp32Snapshot(TH32CS_SNAPTHREAD, 0);
    assert(snapshot != INVALID_HANDLE_VALUE);
    THREADENTRY32 t{sizeof(t)};
    int count = 0;
    if (Thread32First(snapshot, &t)) {
        do {
            if (t.th32OwnerProcessID == GetCurrentProcessId())
                ++count;
        } while (Thread32Next(snapshot, &t));
    }
    CloseHandle(snapshot);
    return count;
}

int main()
{
    using namespace jinc;
    std::promise<void> started;
    auto first = started.get_future();
    const int base = threads();
    FolderStackModel folders(nullptr, 0);
    folders.SetFolders({}, {}, 96);
    BluetoothBatteries bt(nullptr, 0);
    StorageStatus storage(nullptr, 0);
    std::atomic_int calls{0};
    WeatherSource weather(nullptr, 0, [&](const std::atomic_bool&, Weather&) {
        if (++calls == 1) started.set_value();
        return true;
    });
    const int idle = threads();
    printf("inactive worker delta: %d\n",idle-base);
    assert(base==idle);
    weather.SetActive(true);
    weather.SetActive(true);
    assert(first.wait_for(std::chrono::seconds(4)) == std::future_status::ready);
    weather.SetActive(false);
    assert(calls==1);
    puts("PASS on-demand weather, storage, batteries and folder workers");
}
