#pragma once

using plain = int (*)(int);
using quiet = int (*)(int) noexcept;

inline int no_throw(int v) noexcept { return v; }
inline int may_throw(int v) { return v; }
extern "C" inline int c_fn(int v) { return v; }
inline quiet get_quiet() { return no_throw; }
inline plain get_plain() { return may_throw; }
inline quiet g_quiet = no_throw;
inline plain g_plain = may_throw;
struct Pair { quiet q; plain p; };
inline Pair pair() { return Pair{no_throw, may_throw}; }

// Every overload answers 1 for a plain pointer and 2 for a `noexcept` one
inline int first(plain) { return 1; }
inline int first(quiet) { return 2; }
inline int last(quiet) { return 2; }
inline int last(plain) { return 1; }
template <class F> int any(F) { return 1; }
inline int any(quiet) { return 2; }
template <class T> int deduced(T (*)(T)) { return 1; }
template <class T> int deduced(T (*)(T) noexcept) { return 2; }
template <class T> int result(T (*)(T)) { return 1; }
template <class T> long result(T (*)(T) noexcept) { return 2; }
inline int two(plain, int) { return 1; }
inline int two(quiet, int) { return 2; }
inline int by_ref(const plain &) { return 1; }
inline int by_ref(const quiet &) { return 2; }
struct M {
    int k = 0;
    M() {}
    M(plain) : k(1) {}
    M(quiet) : k(2) {}
    int m(plain) { return 1; }
    int m(quiet) { return 2; }
    static int s(plain) { return 1; }
    static int s(quiet) { return 2; }
};
struct Base { int m(plain) { return 1; } };
struct Derived : Base {
    using Base::m;
    int m(quiet) { return 2; }
};
struct Virt {
    virtual int f(plain) { return 1; }
    virtual int f(quiet) { return 2; }
    virtual ~Virt() {}
};
struct Quiet { int m(quiet) { return 1; } };
inline int only(quiet) { return 2; }
inline int run_first(int (*f)(plain)) { return f(may_throw); }

inline bool header_agrees() {
    M m;
    plain v = may_throw;
    return first(no_throw) == 2 && first(v) == 1 && first(c_fn) == 1 && first(get_quiet()) == 2
        && any(v) == 1 && any(get_quiet()) == 2 && deduced(get_quiet()) == 2 && deduced(v) == 1
        && result(v) == 1 && result(no_throw) == 2 && two(v, 1) == 1 && by_ref(get_quiet()) == 2
        && m.m(v) == 1 && M(v).k == 1 && M::s(v) == 1 && Derived().m(v) == 1;
}
