// C++ records whose own `copy` has another shape than Copyable's
// (copyable/cxx_copy_member.k).
#pragma once
#include <cstddef>
#include <string>

struct OddCopy {
    int n;
    int copy(int by) const { return n + by; }
};

struct PinnedCopy {
    int n;
    explicit PinnedCopy(int v) : n(v) {}
    PinnedCopy(const PinnedCopy&) = delete;
    int copy(int by) const { return n + by; }
};

inline OddCopy make_odd(int n) { return OddCopy{n}; }
inline std::string make_str(int n) { return std::string(std::size_t(n), 'x'); }
