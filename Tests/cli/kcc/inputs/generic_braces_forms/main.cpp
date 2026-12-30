#include "forms.k"

#include <cstdio>

int main() {
    int x = 0;
    auto a = forms::whole(1, 2147483645, true);
    auto b = forms::whole(&x, 2147483647, true);
    std::printf("whole %lld %lld %lld %lld\n", (long long)a.k, (long long)a.s, (long long)b.k, (long long)b.s);
    auto c = forms::part(1, 5, true);
    auto d = forms::part(&x, 5, true);
    std::printf("part %g %g %g\n", (double)c.k, (double)c.l[0], (double)c.l[1]);
    std::printf("part %g %g %g\n", (double)d.k, (double)d.l[0], (double)d.l[1]);
}
