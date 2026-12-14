#pragma once

#include <time.h>

namespace slice {
using timespec_s = struct ::timespec;

inline void fill(timespec_s *t) {
    t->tv_sec  = 7;
    t->tv_nsec = 9;
}
} // namespace slice
