#pragma once

namespace fw {
struct Res {
    int v = 0;
    Res() {}
    Res(const Res &) = delete;
    Res(Res &&) = default;
};

// A forwarding reference that hands its argument back.
template <class S> S &&fwd(S &&s) { return static_cast<S &&>(s); }
template <class S> S &fwd_l(S &&s) { return s; }

// A forwarding reference that keeps its argument.
template <class S> void eat(S &&s) { S sink(static_cast<S &&>(s)); (void)sink; }

// Not a forwarding reference: a plain rvalue reference.
inline void take(Res &&r) { Res sink(static_cast<Res &&>(r)); }
} // namespace fw
