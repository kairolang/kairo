#pragma once
#include <string_view>

namespace sizes {
inline int view_size(std::string_view s) { return static_cast<int>(s.size()); }
}
