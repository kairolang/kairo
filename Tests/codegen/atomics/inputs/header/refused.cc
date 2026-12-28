#include "counter.hh"

long long f(::counter::Counter &c, ::counter::Counter &d) {
#if CASE == 1
    return c.hits;
#elif CASE == 2
    c.hits += 1;
#elif CASE == 3
    c.hits = 1;
#elif CASE == 4
    c = d;
#endif
    return 0;
}
