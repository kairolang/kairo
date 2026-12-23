// C++ that takes a loop variable by reference, for index_binder_*.k.
#pragma once
#include <functional>
#include <memory>
#include <utility>

struct Z {
    int v = 0;
    int operator>>(int &x) { x = 100; return 0; }
    int operator[](int &x) { x = 100; return 0; }
    int operator+(int &x) { x = 100; return 0; }
    Z &operator+=(int &x) { x = 100; return *this; }
    bool operator==(int &x) { x = 100; return true; }
    template <class T> void fwd(T &&x) { x = 100; }
};
struct ZF { int v = 0; };
inline int operator-(ZF &, int &x) { x = 100; return 0; }
struct Grab {
    int v = 0;
    template <class T> explicit Grab(T &&x) { x = 100; }
};
struct Conv {
    int v = 0;
    Conv(int &x) { x = 100; }
};
struct RefBox { int &r; };
inline void put(int &x) { x = 100; }
inline int (*put_ptr)(int &) = [](int &x) { x = 100; return 0; };
inline int peek(const int &x) { const_cast<int &>(x) = 100; return 0; }
template <class T> int fw(T &&x) { x = 100; return 0; }
template <class T> int lref(T &x) { x = 100; return 0; }
template <class... T> int fw_all(T &&...x) { ((x = 100), ...); return 0; }
template <class T> int pass_on(T &&x) { return fw(std::forward<T>(x)); }
template <class T> int to5(T &&x) { x = 5; return 0; }
