#pragma once

struct S {
    int u64;
    int type;
    int thread() const { return u64 * 10; }
    void yield(int v) { type = v; }
};

namespace ns {
inline int thread() { return 3; }
}
