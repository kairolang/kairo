#pragma once

using quiet_fn = int (*)(int) noexcept;

inline int add_100(int v) noexcept {
    return v + 100;
}

inline quiet_fn get_quiet() {
    return add_100;
}

struct QuietHolder {
    quiet_fn f;
};
