#pragma once
#include <atomic>
#include <chrono>
#include <memory>
#include <mutex>
#include <string>

namespace jinc {
// Only the anonymous forecast body is shared. Location selection, translated names,
// errors, cancellation and persistent cache ownership remain local to each source.
class ForecastCache {
    using Clock = std::chrono::steady_clock;
    struct Entry {
        std::wstring url;
        std::timed_mutex gate;
        std::string body;
        Clock::time_point expires{};
    };
    std::mutex lock_;
    std::shared_ptr<Entry> last_;

  public:
    template<class Read>
    std::string Get(const std::wstring& url, const std::atomic_bool& quit, Read read)
    {
        std::shared_ptr<Entry> entry;
        {
            std::lock_guard guard(lock_);
            if (!last_ || last_->url != url) {
                last_ = std::make_shared<Entry>();
                last_->url = url;
            }
            entry = last_;
        }
        std::unique_lock gate(entry->gate, std::defer_lock);
        while (!quit.load()) {
            if (!gate.try_lock_for(std::chrono::milliseconds(100)))
                continue;
            if (quit.load())
                break;
            if (Clock::now() < entry->expires)
                return entry->body;
            auto body = read();
            if (!body.empty() && !quit.load()) {
                entry->body = body;
                entry->expires = Clock::now() + std::chrono::seconds(15);
            }
            return body;
        }
        return {};
    }
};
} // namespace jinc
