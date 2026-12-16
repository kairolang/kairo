#pragma once

#include <memory>
#include <vector>

template <class T> int always_copies(const T &t) {
    T c = t;
    return c.v;
}

// None of the rest copies an argument that has a `copy` method.
template <class T>
concept CopiesItself = requires(const T &t) { t.copy(); };

template <class T> int reads(const T &t) { return t.v; }

template <class T> int by_branch(const T &t) {
    if constexpr (CopiesItself<T>) {
        return t.copy().v;
    } else {
        T c = t;
        return c.v;
    }
}

template <class T> int by_overload(const T &t) {
    T c = t;
    return c.v;
}
template <class T>
    requires CopiesItself<T>
int by_overload(const T &t) {
    return t.copy().v;
}

// Uses the argument's own `copy` where it has one, and is asked for a plain
// construction where it has not.
template <class T> struct CopyAlloc {
    using value_type = T;
    CopyAlloc()      = default;
    template <class U> CopyAlloc(const CopyAlloc<U> &) {}
    T *allocate(std::size_t n) { return std::allocator<T>().allocate(n); }
    void deallocate(T *p, std::size_t n) { std::allocator<T>().deallocate(p, n); }
    template <class U>
        requires CopiesItself<U>
    void construct(U *p, const U &u) {
        ::new ((void *)p) U(u.copy());
    }
    bool operator==(const CopyAlloc &) const { return true; }
};

template <class T> class Shelf {
  public:
    Shelf() = default;
    int put(const T &t) {
        all.push_back(t);
        return all.back().v;
    }

  private:
    std::vector<T, CopyAlloc<T>> all;
};
