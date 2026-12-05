#pragma once
// A cv-qualifier on a type that is a reference is ignored ([dcl.ref]/1): with
// S = U&, `const S` is `U&`.
struct Cq { int v = 1; };

template <class S> const S cret(S &&s) { return s; }
template <class S> const S &&cfwd(S &&s) { return static_cast<S &&>(s); }
