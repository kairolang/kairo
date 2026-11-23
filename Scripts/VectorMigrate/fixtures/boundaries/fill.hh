#pragma once
#include <vector>

/// Appends the squares of 0..n to `out`.
inline void fill_squares(std::vector<unsigned> &out, unsigned n) {
    for (unsigned i = 0; i < n; ++i) {
        out.push_back(i * i);
    }
}
