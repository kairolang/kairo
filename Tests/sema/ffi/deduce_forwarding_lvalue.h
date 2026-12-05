#pragma once
// Function templates over a forwarding reference `S&&`.
struct Cp { int v = 1; };
struct Mv {
    int v = 2;
    Mv() = default;
    Mv(const Mv &) = delete;
    Mv(Mv &&) = default;
};

// Hands the argument back, as `S&&`, as `S&`, and as `S` by value (a
// reference when S is deduced from an lvalue).
template <class S> S &&idf(S &&s) { return static_cast<S &&>(s); }
template <class S> S &idl(S &&s) { return s; }
template <class S> S idv(S &&s) { return static_cast<S &&>(s); }
