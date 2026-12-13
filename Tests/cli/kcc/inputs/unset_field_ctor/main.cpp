#include "rec.k"
#include <cstdio>

int main() {
    int x = 5;
    rec::Rec r(&x, true);
    std::printf("[C++] %d %d %d\n", *r.p, r.ok ? 1 : 0, r.n);
    std::printf("[C++] read %d\n", rec::read_rec(r));
    bool fl[2] = {false, true};
    rec::Holder h(rec::Rec(&x, false), fl);
    std::printf("[C++] holder %d %d %d\n", h.r.ok ? 1 : 0, h.flags[0] ? 1 : 0, h.flags[1] ? 1 : 0);
    rec::Kid k(rec::Box(true));
    std::printf("[C++] kid %d %d\n", k.on ? 1 : 0, k.w);
    std::printf("[Kairo] %d\n", rec::kairo_built(&x));
}
