#pragma once
using quiet = int (*)(int) noexcept;
using install_quiet = void (*)(quiet);
struct quiet_pair {
    quiet a;
    quiet b;
};
struct quiet_table {
    quiet act;
    quiet tab[2];
};
inline int twice_x(int x) noexcept { return 2 * x; }
extern "C" inline int twice_cl(int x) { return 2 * x; }
inline quiet_table make_quiet() { return quiet_table{twice_x, {twice_x, twice_x}}; }
inline int apply_quiet(quiet f, int x) { return f(x); }
inline int maybe_quiet(quiet f) { return f ? f(1) : -1; }
inline int apply_quiet_pair(const quiet_pair &p) { return p.a(1) + p.b(2); }
inline void install_with(install_quiet i) { i(twice_x); }
