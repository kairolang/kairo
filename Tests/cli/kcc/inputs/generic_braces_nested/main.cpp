#include "nested.k"

#include <cstdio>

int main() {
    int x = 0;
    auto p = nested::plain(1);
    auto q = nested::plain(&x);
    std::printf("plain %.17g %.17g\n", p.g[1][1], q.g[1][1]);
    auto b = nested::built(1);
    auto c = nested::built(&x);
    std::printf("built %g %.17g %g %.17g\n", b.g[0][1], b.g[1][1], c.g[0][1], c.g[1][1]);
    auto m = nested::mixed(1);
    auto n = nested::mixed(&x);
    std::printf("mixed %.17g %.17g\n", m.g[1][1][0], n.g[1][1][0]);
    std::printf("passed %g %g\n", nested::passed(1), nested::passed(&x));
}
