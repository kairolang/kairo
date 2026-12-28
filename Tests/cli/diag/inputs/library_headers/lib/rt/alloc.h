#pragma once
#include <rt/alloc.h>

inline int own(int read, int not_read) {
    int spare;
    KAIRO_TEST_LOCAL(from_macro);
    return read;
}

struct Held {
    int v = 0;
    [[deprecated("use Fresh")]] ~Held() {}
};
