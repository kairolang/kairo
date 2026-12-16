#pragma once

#include <vector>

// Each copies its `const T &` argument, whatever T is.
template <class T> T give_back(const T &t) { return t; }
template <class T> int in_auto(const T &t) {
    auto c = t;
    return c.v;
}
template <class T> int in_cast(const T &t) { return T(t).v; }
template <class T> int in_new(const T &t) {
    T *p  = new T(t);
    int n = p->v;
    delete p;
    return n;
}

namespace shapes {
template <class T> int second(const T &t) {
    T c = t;
    return c.v;
}
template <class U> int first(const U &u) { return shapes::second(u); }
} // namespace shapes

template <class T> class Holder {
  public:
    Holder() = default;
    int keep(const T &t) { return store(t); }
    int push(const T &t) {
        all.push_back(t);
        return 1;
    }

  private:
    int store(const T &t) {
        T c = t;
        return c.v;
    }
    std::vector<T> all;
};
