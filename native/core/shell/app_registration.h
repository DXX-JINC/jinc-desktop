// Windows integration is owned by the installer.
#pragma once

#include "product.g.h"

#include <string>

namespace jinc {

inline constexpr auto& kAppId = product::kAppId;

bool IsRegisteredApplication(const std::wstring& directory);

} // namespace jinc
