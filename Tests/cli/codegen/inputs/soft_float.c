#if defined(__KAIRO_SOFT_FLOAT__) != defined(WANT_SOFT)
#error "__KAIRO_SOFT_FLOAT__ is wrong"
#endif

double scale(double x, double y) { return x * y; }

#ifdef LONG
long double twice(long double v) { return v * 2; }
#endif
