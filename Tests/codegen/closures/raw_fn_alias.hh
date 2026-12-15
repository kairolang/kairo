#pragma once

// `unsigned long long` is a u64 that 64-bit Linux spells `unsigned long`: the
// same word, another C++ type.
using wide_fn = unsigned long long (*)(unsigned long long);

inline unsigned long long twice(unsigned long long v) { return v * 2; }
inline wide_fn get_wide() { return &twice; }
inline wide_fn global_wide = &twice;
struct Wide { wide_fn f; };

inline unsigned long long run_wide(wide_fn f, unsigned long long v) { return f(v); }
inline bool is_twice(wide_fn f) { return f == &twice; }
