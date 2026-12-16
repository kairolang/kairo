#include <stdarg.h>
#ifdef READ
double sum(int n, ...) {
    va_list ap;
    va_start(ap, n);
    double s = 0;
    while (n--)
        s += va_arg(ap, double);
    va_end(ap);
    return s;
}
#elif defined(READ_STRUCT)
struct pair { double a; long b; };
long take(int n, ...) {
    va_list ap;
    va_start(ap, n);
    struct pair p = va_arg(ap, struct pair);
    va_end(ap);
    return p.b;
}
#elif defined(PASS)
int print(const char *f, ...);
int show(double x) { return print("%f", x); }
#elif defined(WIDE)
long double wide(long double a) { return a + 1.0L; }
int calls(void) { return wide(2.0L) > 2.0L; }
#elif defined(WIDE_MEMORY)
double narrow(long double *p) { return *p; }
#elif defined(LIBRARY)
#ifdef __cplusplus
extern "C"
#endif
double sin(double);
double wave(double x) { return sin(x) / 2; }
#else
/* Nothing here is refused: integers through `...`, a long double copied, an
   inline function that takes one and is never called. */
static inline long double unused(long double a) { return a * 2; }
int print(const char *f, ...);
long first(int n, ...) {
    va_list ap;
    va_start(ap, n);
    long v = va_arg(ap, long);
    va_end(ap);
    return v;
}
void copy(long double *a, long double *b) { *a = *b; }
int show(double x) { return print("%d %p", (int)x, (void *)&x); }
#endif
