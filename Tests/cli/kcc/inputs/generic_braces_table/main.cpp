#include "tables.k"

#include <cstdio>

template <class R>
static void show(const char *name, const R &r) {
    std::printf("%s %.17g %.17g %.17g %.17g %lld %lld %lld %lld %lld\n", name,
                static_cast<double>(r.k[0]), static_cast<double>(r.k[3]),
                static_cast<double>(r.g[0][1]), static_cast<double>(r.g[1][1]),
                static_cast<long long>(r.n[0]), static_cast<long long>(r.n[1]),
                static_cast<long long>(r.n[3]), static_cast<long long>(r.c[0]),
                static_cast<long long>(r.c[2]));
}

int main() {
    int x = 0;
    show("braces", tables::braces(1));
    show("braces", tables::braces(&x));
    show("named", tables::named(1));
    show("named", tables::named(&x));
}
