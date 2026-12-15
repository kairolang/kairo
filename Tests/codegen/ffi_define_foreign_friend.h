#pragma once
// Functions declared here and defined in Kairo, beside a class whose private
// members make it befriend every function of its file. boom throws for a
// negative argument.
int boom(int x);

struct Item {
    int v = 0;
};

namespace lib {
int plain(int x);
int item(const Item &it);
int sure(int x) noexcept;
int maybe(int x) noexcept(false);
struct W {
    int v = 1;
    int get(int x) const;
    int keep(int x) const noexcept;
    int operator+(int x) const;
    static int make(int x);
    static int hold(int x) noexcept;
};
} // namespace lib

// 0 when every exception arrives here and noexcept() answers as declared.
int check();
int abort_free();
int abort_member();
int abort_static();
