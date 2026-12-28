#include "counter.hh"
extern "C" int printf(const char *, ...);

template <class T> constexpr int swaps(T held, T want) {
    ::__kairo_atomic<T> n(held);
    return __kairo_atomic_cas(&n, &want, T(1));
}

// 1 where the exchange wrote: the same zero, a zero of the other sign, the same
// NaN; at compile time, then in the running program.
template <class T> void exchanges() {
    constexpr T nan = T(__builtin_nan(""));
    constexpr int same = swaps(T(0), T(0)), sign = swaps(T(0), -T(0)), nans = swaps(nan, nan);
    volatile T zero = 0, held = nan;
    T z = zero, h = held;
    printf("%d%d%d %d%d%d\n", same, sign, nans, swaps(z, z), swaps(z, -z), swaps(h, h));
}

int main() {
    ::counter::Counter c;
    ::counter::bump(&c);
    __kairo_atomic_fetch_add(&c.hits, 40);
    printf("%lld %d\n", (long long)__kairo_atomic_load(&c.hits), c.tag);
    __kairo_atomic_store(&c.hits, 5);
    printf("%lld %zu\n", (long long)__kairo_atomic_load(&c.hits), alignof(decltype(c.hits)));
    exchanges<float>();
    exchanges<double>();
    return 0;
}
