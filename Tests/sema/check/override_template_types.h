#pragma once
#include <stddef.h>
// What a template's methods return and take: a nested type, a typename type,
// a pointer, an integer, a type of another template, a function pointer.
// `usize` is size_t; where that is `unsigned long`, the plain spelling too.
#ifdef __linux__
typedef unsigned long Word;
#else
typedef size_t Word;
#endif
template <class T> struct Id { typedef T type; typedef int fixed; };
template <class T> struct Other {
    enum Mode { A = 1, B = 2 };
    struct Row { T v; };
};
template <class T> struct Plain {
    enum Mode { A = 1, B = 2 };
    struct Row { T v; };
    int v = 1;
    virtual Mode mode(T) { return A; }
    virtual Row row(T x) { return Row{x}; }
    virtual typename Id<T>::type get(T x) { return x; }
    virtual int put(typename Id<T>::type) { return 1; }
    virtual typename Id<T>::fixed fixed(T) { return 1; }
    virtual int* raw(T) { return &v; }
    virtual Word count(T) { return 1; }
    virtual typename Other<T>::Mode other(T) { return Other<T>::A; }
    virtual int (*call(T))(T*) { return nullptr; }
    virtual ~Plain() = default;
};
template <class T> int ask_mode(Plain<T>* p) { return (int)p->mode(1); }
template <class T> T ask_row(Plain<T>* p) { return p->row(1).v; }
template <class T> T ask_get(Plain<T>* p) { return p->get(1); }
template <class T> int ask_put(Plain<T>* p) { return p->put(1); }
template <class T> int ask_fixed(Plain<T>* p) { return p->fixed(1); }
template <class T> int ask_raw(Plain<T>* p) { return *p->raw(1); }
template <class T> int ask_count(Plain<T>* p) { return (int)p->count(1); }
template <class T> int ask_other(Plain<T>* p) { return (int)p->other(1); }
template <class T> int ask_call(Plain<T>* p) { return p->call(1)(nullptr); }
inline int ask_double(Plain<double>* p) {
    return ask_mode(p) * 100 + (int)ask_row(p) * 10 + (int)ask_get(p);
}
inline int ask_more(Plain<double>* p) {
    return ask_put(p) * 1000 + ask_raw(p) * 100 + ask_count(p) * 10 + ask_other(p);
}
inline int ask_int(Plain<int>* p) {
    return ask_fixed(p) * 100 + ask_raw(p) * 10 + ask_count(p);
}
inline int ask_fn(Plain<int>* p) { return ask_call(p); }

// A value parameter; a method that returns a reference to the argument.
template <class T, int N> struct Buffer {
    int v = N;
    T t{};
    virtual int& at(T) { return v; }
    virtual T& item(T) { return t; }
    virtual int val(T) { return v; }
    virtual int* raw(T) { return &v; }
    int pointee() { return *item(T{}); }
    virtual ~Buffer() = default;
};
inline int ask_buffer(Buffer<int, 4>* p) { return p->at(1) * 10 + *p->raw(1); }

// Which body serves `Tt<By, T>` is a template argument's to say.
template <template <class> class C, class T> struct Tt {
    virtual int put(T) final { return 1; }
    virtual ~Tt() = default;
};
template <class T> struct By { T v; };
template <class T> struct Tt<By, T> {
    virtual int put(T) { return 2; }
    virtual ~Tt() = default;
};
struct Closed : Tt<By, int> {};
template <class T> struct Opened : Tt<By, T> {};
inline int ask_tt(Tt<By, int>* p) { return p->put(1); }
