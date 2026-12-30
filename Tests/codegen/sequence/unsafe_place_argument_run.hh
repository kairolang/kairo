#pragma once
#include <string>
struct D { int v = 3; ~D() {} };
struct Owner {
    D d, other, row[3];
    std::string s = "abc";
    int n = 0;
    D *ptr() { return &d; }
    std::string *text() { return &s; }
};
inline const void *seen = nullptr;
inline int f(const D &a) { seen = &a; return 1; }
inline int f(D &&a) { seen = &a; return 2; }
inline int g(const std::string &a) { seen = &a; return 1; }
inline int g(std::string &&a) { seen = &a; return 2; }
inline void look(const void *p) { seen = p; }
inline bool at_d(const Owner &o) { return seen == &o.d; }
inline bool at_row(const Owner &o) { return seen == &o.row[1]; }
inline bool at_s(const Owner &o) { return seen == &o.s; }
