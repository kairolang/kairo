#pragma once

template <class T> struct Plain {
    T v;
    bool operator==(const Plain& o) { return v == o.v; }
};

template <class T> struct Sum {
    T v;
    Sum operator+(const Sum& o) { return Sum{v + o.v}; }
};

template <class T> struct Cmp {
    T v;
    bool operator==(const Cmp& o) const { return v == o.v; }
};

template <class T> struct Both {
    T v;
    bool operator==(const Both& o) { return v == o.v; }
    bool operator==(const Both& o) const { return v == o.v; }
};

template <class T> struct Freed {
    T v;
    bool operator==(const Freed& o) { return v == o.v; }
};

template <class T> bool operator==(const Freed<T>& a, const Freed<T>& b) {
    return a.v == b.v;
}
