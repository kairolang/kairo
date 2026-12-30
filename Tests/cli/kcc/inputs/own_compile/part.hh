#pragma once

inline int part(int a) {
#ifdef LOUD
    int spare = 1;
#endif
    return a;
}

[[gnu::pure]] inline int same(int a) { return a; }
