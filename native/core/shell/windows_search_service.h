// Read-only Windows Search status and the separate, user-confirmed service start action.
#pragma once

namespace jinc::filesearch {
enum class WindowsSearchState { Unavailable, Stopped, Running };
WindowsSearchState WindowsSearchStatus();
int ConfirmEnableWindowsSearch();
} // namespace jinc::filesearch
