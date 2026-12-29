// Octans 2.1.27 list --json, API v3 (engine/engine.c: octans_engine_format_json).
#pragma once
#include "shell/bluetooth_batteries.h"
#include "utf8_util.h"
#include <winrt/Windows.Data.Json.h>
#include <winrt/Windows.Foundation.Collections.h>
#include <algorithm>
#include <cmath>
#include <optional>
#include <set>
#include <string_view>

namespace jinc {
struct OctansBattery {
    BluetoothBattery battery;
    bool bluetooth = false;
};

inline std::optional<std::vector<OctansBattery>> ParseOctansBatteryJson(std::string_view payload)
{
    using namespace winrt::Windows::Data::Json;
    try {
        JsonObject root{nullptr};
        if (!JsonObject::TryParse(Utf8ToWide(payload), root) || root.GetNamedNumber(L"api_version", 0) != 3)
            return std::nullopt;
        auto list = root.GetNamedArray(L"devices", nullptr);
        if (!list || list.Size() > 256 || root.GetNamedNumber(L"count", -1) != list.Size())
            return std::nullopt;
        std::vector<OctansBattery> result;
        std::set<std::wstring> ids;
        for (const auto& item : list) {
            if (item.ValueType() != JsonValueType::Object)
                continue;
            const auto d = item.GetObject();
            auto stringField = [&](const wchar_t* key) -> std::wstring {
                const auto value = d.GetNamedValue(key, nullptr);
                return value && value.ValueType() == JsonValueType::String ? std::wstring(value.GetString()) : std::wstring{};
            };
            auto numberField = [&](const wchar_t* key) -> int {
                const auto value = d.GetNamedValue(key, nullptr);
                if (!value || value.ValueType() != JsonValueType::Number)
                    return -1;
                const double v = value.GetNumber();
                return std::isfinite(v) && v >= 0 && v <= 100 && std::floor(v) == v ? int(v) : -1;
            };
            auto boolField = [&](const wchar_t* key) {
                const auto value = d.GetNamedValue(key, nullptr);
                return value && value.ValueType() == JsonValueType::Boolean && value.GetBoolean();
            };
            if (stringField(L"power_state") == L"offline")
                continue;
            const auto id = stringField(L"id");
            std::wstring name = stringField(L"name");
            if (id.empty() || name.empty() || name.size() > 256 || ids.contains(id))
                continue;
            int percent = numberField(L"battery_percent");
            // The face has one value per device: prefer Octans' aggregate; otherwise use
            // the lower of two reported earbud levels, or the sole reported earbud level.
            if (percent < 0 && boolField(L"battery_parts")) {
                const int left = numberField(L"battery_left"), right = numberField(L"battery_right");
                percent = left < 0 ? right : right < 0 ? left : std::min(left, right);
            }
            const auto power = stringField(L"power_state");
            if (power == L"sleeping" && percent == 0) percent = -1;
            if (percent < 0 && power != L"sleeping" && power != L"charging" && power != L"full")
                continue;
            const auto kind = stringField(L"kind");
            BluetoothKind k = BluetoothKind::Other;
            if (kind == L"mouse") k = BluetoothKind::Mouse;
            else if (kind == L"keyboard") k = BluetoothKind::Keyboard;
            else if (kind == L"headset" || kind == L"earbuds" || kind == L"speaker") k = BluetoothKind::Headset;
            else if (kind == L"gamepad") k = BluetoothKind::Gamepad;
            else if (kind == L"stylus") k = BluetoothKind::Pen;
            ids.insert(id);
            result.push_back({{std::move(name), k, percent, boolField(L"is_estimated"), power == L"charging", power == L"full"}, stringField(L"conn") == L"bluetooth"});
        }
        return result;
    } catch (const winrt::hresult_error&) {
        return std::nullopt;
    }
}
} // namespace jinc
