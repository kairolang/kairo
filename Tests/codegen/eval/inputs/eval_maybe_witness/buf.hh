#pragma once

// Its constructor and destructor are not constexpr: no literal type
template <class T> struct Buf {
    T v{};
    Buf() {}
    ~Buf() {}
    constexpr int len() const { return 3; }
    constexpr Buf dup() const { return Buf(); }
};
