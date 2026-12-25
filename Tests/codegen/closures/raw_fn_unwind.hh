#pragma once
#include <stdexcept>
inline int thrower(int x) { if (x < 0) throw std::invalid_argument("negative"); return x; }
inline int (*get_cb())(int) { return thrower; }
