#pragma once
// u64 is `unsigned long` here: the other C type of its width needs an adapted
// entry.
inline unsigned long long adapted_wide(unsigned long long x) noexcept { return x; }
