#pragma once
// Iterator whose operator== / != are hidden friends of a CRTP base.
template <class D, class T> struct IterFacade {
    friend bool operator==(const D &a, const D &b) { return a.equal_to(b); }
    friend bool operator!=(const D &a, const D &b) { return !a.equal_to(b); }
};
template <class T> struct Opt { T v; bool operator==(const Opt &o) const { return v == o.v; } };
template <class T> struct SpecIter : IterFacade<SpecIter<T>, T> {
    T *p = nullptr;
    SpecIter() = default;
    explicit SpecIter(T *q) : p(q) {}
    bool equal_to(const SpecIter &o) const { return p == o.p; }
    SpecIter &operator++() { ++p; return *this; }
    SpecIter operator++(int) { auto t = *this; ++p; return t; }
    T *operator*() const { return p; }
    T *operator->() const { return p; }
};
struct Spec { int v; bool ok() const { return v > 0; } };
struct Range { SpecIter<Spec> b, e; SpecIter<Spec> begin() const { return b; } SpecIter<Spec> end() const { return e; } };
struct Tmpl { Spec arr[3] = {{1},{-1},{5}}; Range specializations() { return Range{SpecIter<Spec>(arr), SpecIter<Spec>(arr + 3)}; } };
