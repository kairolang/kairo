#pragma once

template <class T>
struct Equation {
    constexpr virtual T f(T x) const noexcept             = 0;
    constexpr virtual T solve(T a, T b) const noexcept    = 0;
    constexpr virtual ~Equation()                         = default;
};
