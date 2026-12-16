#pragma once

// Nothing here is noexcept unless it says so.
using handler = void (*)(int);
using quiet_fn = int (*)(int) noexcept;

inline int last = 0;
inline void on(int v) { last = v; }
inline handler get_handler() { return &on; }
inline handler global_handler = &on;
struct Holder { handler h; };

inline int run_quiet(quiet_fn f, int v) { return f(v); }
inline quiet_fn global_quiet = nullptr;
inline int call_global_quiet(int v) { return global_quiet(v); }
struct Quiet { quiet_fn f; };
