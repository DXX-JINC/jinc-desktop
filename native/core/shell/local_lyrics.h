#pragma once
#include <windows.h>
#include <algorithm>
#include <filesystem>
#include <fstream>
#include <memory>
#include <string>
#include <vector>

namespace jinc {
struct LocalLyrics {
    struct Line { long long us; std::wstring text; };
    std::vector<Line> lines;

    const std::wstring& At(long long us, const std::wstring& fallback) const {
        auto it = std::upper_bound(lines.begin(), lines.end(), us, [](auto time, const Line& l){ return time < l.us; });
        return it == lines.begin() || (it-1)->text.empty() ? fallback : (it-1)->text;
    }

    static long long Time(std::wstring_view s) {
        auto colon = s.find(L':');
        if (colon < 1 || colon > 3 || s.size() < colon+3 || s.size() > colon+7) return -1;
        int value = 0;
        for (size_t i=0; i<s.size(); ++i) {
            if (i == colon) { value *= 60; continue; }
            if (i == colon+3) {
                if (s[i] != L'.' || i+1 == s.size()) return -1;
                continue;
            }
            if (s[i] < L'0' || s[i] > L'9' || (i == colon+1 && s[i] > L'5')) return -1;
            int digit = s[i]-L'0';
            if (i == colon+1) value += digit*10;
            else if (i == colon+2) value += digit;
            else value = value*10 + digit;
        }
        for (size_t i=std::max(s.size(),colon+4); i<colon+7; ++i) value *= 10;
        return value*1000LL;
    }

    static std::shared_ptr<const LocalLyrics> Load(const std::filesystem::path& folder, const std::wstring& artist, const std::wstring& title) {
        if (title.empty()) return {};
        for (auto name : {artist + L" - " + title, title}) {
            if (name.size()>240 || name.find_first_of(L"\\/:*?\"<>|")!=name.npos || name.find(L'\0')!=name.npos) continue;
            auto path = folder / (name + L".lrc");
            std::error_code ec;
            auto size = std::filesystem::file_size(path,ec);
            if (ec || !size || size>524288) continue;
            std::string bytes(size,0);
            if (!std::ifstream(path,std::ios::binary).read(bytes.data(),size)) continue;
            std::wstring data(size,0);
            int n = MultiByteToWideChar(CP_UTF8,MB_ERR_INVALID_CHARS,bytes.data(),int(size),data.data(),int(size));
            if (!n) continue;
            data.resize(n);
            auto result = std::make_shared<LocalLyrics>();
            std::wstring_view rest(data);
            if (rest.front()==0xfeff) rest.remove_prefix(1);
            while (!rest.empty() && result->lines.size()<10000) {
                auto row = rest.substr(0,rest.find_first_of(L"\r\n"));
                rest.remove_prefix(std::min(rest.size(),row.size()+1));
                std::vector<long long> times;
                while (row.starts_with(L"[") && times.size()<16) {
                    auto end=row.find(L']');
                    if (end==row.npos) break;
                    auto time=Time(row.substr(1,end-1));
                    if (time<0) break;
                    times.push_back(time);
                    row.remove_prefix(end+1);
                }
                for (auto time : times) result->lines.push_back({time,std::wstring(row.substr(0,512))});
            }
            std::stable_sort(result->lines.begin(),result->lines.end(),[](auto& a,auto& b){return a.us<b.us;});
            if (!result->lines.empty()) return result;
        }
        return {};
    }
};
}
