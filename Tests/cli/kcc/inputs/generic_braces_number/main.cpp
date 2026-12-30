#include "gb.k"
#include <cstdio>
#include <vector>

// it has no operators: a sum is worked out before it is made
struct Implicit {
    double n = 0;
    Implicit() = default;
    Implicit(double v) : n(v) {}
};

struct Explicit {
    double n = 0;
    Explicit() = default;
    explicit Explicit(double v) : n(v) {}
};

// the explicit constructor is the better match of an int, and is not asked
struct Both {
    long n = 0;
    Both() = default;
    explicit Both(int) : n(-1) {}
    Both(long v) : n(v) {}
};

union Union {
    double d;
    Union() : d(0) {}
    Union(double v) : d(v) {}
};

// its sums are those of int: a number is not worked out in it
struct Converts {
    double n = 0;
    Converts() = default;
    Converts(double v) : n(v) {}
    operator int() const { return static_cast<int>(n); }
};

int main() {
    auto w = gb::zero();
    std::printf("f256 %g %g\n", static_cast<double>(gb::seven(&w).k), static_cast<double>(gb::half(&w).k));
    long l = 0;
    std::printf("long %ld\n", gb::seven(&l).k);
    Implicit i;
    std::printf("implicit %g %g %g\n", gb::seven(&i).k.n, gb::half(&i).k.n, gb::sum(&i).k.n);
    Union u;
    std::printf("union %g %g %g\n", gb::seven(&u).k.d, gb::half(&u).k.d, gb::sum(&u).k.d);
    Converts c;
    std::printf("converts %g %g %g\n", gb::halves(&c).k.n, gb::minus(&c).k.n, gb::sum(&c).k.n);
    std::printf("f256 %g %g\n", static_cast<double>(gb::halves(&w).k), static_cast<double>(gb::minus(&w).k));
    Both b;
    std::printf("both %ld\n", gb::seven(&b).k.n);
#ifdef VECTOR
    std::vector<int> v;
    std::printf("vector %zu\n", gb::seven(&v).k.size());
#endif
#ifdef EXPLICIT
    Explicit e;
    std::printf("explicit %g\n", gb::seven(&e).k.n);
#endif
#ifdef FRACTION
    Explicit f;
    std::printf("explicit %g\n", gb::half(&f).k.n);
#endif
}
