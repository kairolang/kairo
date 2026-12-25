#pragma once
inline int runs = 0;

// The copy is trivial, and the template is the better match for an object
// that is not const.
struct Taker {
    int v;
    Taker() = default;
    Taker(const Taker &) = default;
    template <class T> Taker(T &&) : v(7) { ++runs; }
};
using TakerName = Taker;

struct Setter {
    int v;
    Setter &operator=(const Setter &) = default;
    template <class T> Setter &operator=(T &&) {
        ++runs;
        return *this;
    }
};

struct Aggregate {
    Taker t;
    int k;
};

// The template takes every type but its own class.
struct Picky {
    int v;
    Picky() = default;
    Picky(const Picky &) = default;
    template <class T>
        requires(!__is_same(__remove_cvref(T), Picky))
    Picky(T &&) : v(7) { ++runs; }
};

struct Counted {
    int v;
    Counted() = default;
    Counted(const Counted &o) : v(o.v) { ++runs; }
};
[[gnu::const]] inline int by_const(const Counted c) { return 1; }

enum Flag { fa = 1, fb = 2 };
using FlagName = Flag;
template <class T>
    requires(__is_enum(T))
inline int operator|(T a, T b) {
    ++runs;
    return int(a) + int(b);
}
template <class T>
    requires(__is_enum(T))
inline int operator~(T a) {
    ++runs;
    return -int(a) - 1;
}

template <class T> struct Slot {
    int v;
    [[gnu::pure]] int get() const { return 1; }
    [[gnu::pure]] int kept() const { return 1; }
};
template <> inline int Slot<int>::get() const {
    ++runs;
    return 2;
}
template <> [[gnu::pure]] inline int Slot<int>::kept() const { return 3; }

template <class T> struct Start {
    int v;
};
template <> struct Start<int> {
    int v;
    Start() : v(1) { ++runs; }
};
