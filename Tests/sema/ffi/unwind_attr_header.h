#pragma once
extern "C" int c_sure(int x) noexcept;
namespace lib {
int open(int x);
int open2(int x);
int sure(int x) noexcept;
int sure2(int x) noexcept;
struct W {
    int get(int x) const;
    int keep(int x) const noexcept;
    static int make(int x) noexcept;
};
} // namespace lib
