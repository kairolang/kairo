#pragma once
// Partial specializations whose arguments name their own template
// parameters. Elem is declared here so that the first `Elem[N]` clang forms,
// and so the canonical type every later one shares, is the partial
// specialization's own.
struct Elem { int x; };
template <class T> struct Wrap { T t; };

template <class T> struct Box { static int get() { return 1; } };
template <int N> struct Box<Elem[N]> {
    static int get() { return N; }
    template <class O> static int with(O &o) { return o.x + N; }
    int v;
};

// A nested template-id argument.
template <class T> struct Held { static int get() { return 1; } };
template <int N> struct Held<Wrap<Elem[N]>> {
    static int get() { return 10 * N; }
};

// A member partial specialization of a class template.
template <class T> struct Outer {
    template <class U> struct In { static int get() { return 1; } };
    template <int N> struct In<Elem[N]> {
        static int get() { return 100 * N; }
        struct Deep { int d; };
    };
};

// A value parameter as the argument, and a template template parameter.
template <class T, int K> struct Pair { static int get() { return 1; } };
template <int N> struct Pair<char, N> { static int get() { return 1000 * N; } };
template <class T> struct Tmpl { static int get() { return 1; } };
template <template <class> class TT> struct Tmpl<TT<int>> {
    static int get() { return 10000; }
};

inline int use_box() { Elem e{1}; return Box<Elem[4]>::get() + Box<Elem[4]>::with(e); }
inline int use_held() { return Held<Wrap<Elem[3]>>::get(); }
inline int use_in() { return Outer<int>::In<Elem[2]>::get(); }
inline int use_pair() { return Pair<char, 5>::get(); }
inline int use_tmpl() { return Tmpl<Wrap<int>>::get(); }
