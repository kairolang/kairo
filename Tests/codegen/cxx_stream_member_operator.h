// basic_ostream's overload shapes without the library: a sink with no copy,
// a member operator<< per argument type, and a forwarding template that
// hands the sink back and admits only an rvalue one.
#pragma once
#include <cstdint>
#include <type_traits>
#include <utility>

namespace memop {
struct Base {
    int id = 1;
};
struct Derived : Base {};

inline Derived* derived() {
    static Derived d;
    return &d;
}

struct Sink {
    int last = 0;
    Sink() = default;
    Sink(const Sink&) = delete;
    Sink(Sink&&) = default;
    Sink& operator<<(std::uint64_t) {
        last = 1;
        return *this;
    }
    Sink& operator<<(Base*) {
        last = 2;
        return *this;
    }
    Sink& operator<<(const void*) {
        last = 3;
        return *this;
    }
};

template <class S, class T,
          std::enable_if_t<!std::is_lvalue_reference<S>::value && std::is_same<S, Sink>::value, int> = 0>
S&& operator<<(S&& s, const T&) {
    s.last = 9;
    return std::move(s);
}

inline int pick(Base*) { return 2; }
inline int pick(const void*) { return 3; }
}  // namespace memop
