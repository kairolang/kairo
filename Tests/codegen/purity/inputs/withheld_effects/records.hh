#pragma once
inline int made = 0;
inline int made_count() { return made; }
typedef struct { int v = ++made; } Unnamed;
union Either { int v; float f; Either() : v(++made) {} };
struct Counted { int v; Counted() : v(++made) {} };
template <class T> struct Outer { struct Inner { T v; Inner() : v(++made) {} }; };
enum Flag { flag_a = 1, flag_b = 2 };
template <class T>
    requires(__is_enum(T))
inline int operator|(T x, T y) { ++made; return int(x) | int(y); }
struct Addressed { int v; Addressed *operator&() { ++made; return this; } };
struct PerThread { static inline thread_local int t = ++made; };
