#pragma once
#include <string_view>

template <class T> struct def {};
template <class T> struct other {};
template <class T, class U = def<T>> struct box { T v; };

inline int take(box<int> b) { return b.v; }
inline box<int, def<int>> make() { box<int, def<int>> b; b.v = 7; return b; }

using ibox  = box<int>;
using ibox2 = box<int, def<int>>;
inline ibox make_alias() { ibox b; b.v = 5; return b; }
inline int take_alias2(ibox2 b) { return b.v; }

inline box<int, other<int>> make_other() { box<int, other<int>> b; b.v = 1; return b; }

// One specialization reached through two aliases in two namespaces, with a
// non-type argument and a defaulted one.
template <int N> struct arr { int v[N]; };
template <class T, int N = 4> struct nt { T v; };
namespace p { using A = arr<3>; using N1 = nt<int>; }
namespace q { using B = arr<3>; using N2 = nt<int, 4>; }
inline p::A mk_arr() { p::A a{}; a.v[0] = 2; return a; }
inline int use_arr(q::B b) { return b.v[0]; }
inline p::N1 mk_nt() { p::N1 a{}; a.v = 3; return a; }
inline int use_nt(q::N2 b) { return b.v; }

// Two class templates of one name in two namespaces: different types.
namespace fmtx {
template <class Char> struct basic_string_view { const Char* p; };
inline int runtime(basic_string_view<char>) { return 0; }
}
namespace na { template <class T> struct sv { T v; }; }
namespace nb {
template <class T> struct sv { T v; };
inline int f(sv<int>) { return 0; }
inline na::sv<int> g() { return {}; }
}
