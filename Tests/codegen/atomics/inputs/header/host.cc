#include "counter.hh"
extern "C" int printf(const char *, ...);

int main() {
    ::counter::Counter c;
    ::counter::bump(&c);
    __kairo_atomic_fetch_add(&c.hits, 40);
    printf("%lld %d\n", (long long)__kairo_atomic_load(&c.hits), c.tag);
    __kairo_atomic_store(&c.hits, 5);
    printf("%lld %zu\n", (long long)__kairo_atomic_load(&c.hits), alignof(decltype(c.hits)));
    return 0;
}
