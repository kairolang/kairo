#pragma once

// members with two overloads each, so a generic body leaves the choice to the
// instance: a `const T&` reader, a class whose one specialization only reads,
// and one that hands its argument back
template <class T> struct Reader {
    void take(const T &) {}
    void take(const T &, int) {}
};

template <class T> struct Keeper {
    void take(const T &) {}
    void take(T &&t) { T kept(static_cast<T &&>(t)); }
};

struct Plain {
    int id;
};

template <class T> struct Mixed {
    void take(const T &) {}
    void take(T &&t) { T kept(static_cast<T &&>(t)); }
};

template <class T> struct Mixed<T *> {
    void take(T *const &) {}
};

template <class T> struct Back {
    T &&take(T &&t) { return static_cast<T &&>(t); }
    const T &take(const T &t) { return t; }
};
