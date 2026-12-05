#pragma once
// A forwarding reference `S&&` handed back, as `S&&` and as `S` by value.
struct Cp { int v = 1; };
struct Mv {
    int v = 2;
    Mv() = default;
    Mv(const Mv &) = delete;
    Mv(Mv &&) = default;
};

template <class S> S &&idf(S &&s) { return static_cast<S &&>(s); }
template <class S> S idv(S &&s) { return static_cast<S &&>(s); }

inline void bump(Cp &c) { c.v += 10; }
inline void bump_mv(Mv &m) { m.v += 10; }
