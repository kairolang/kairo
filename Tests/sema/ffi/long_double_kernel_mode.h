inline long double ld_of(int v) { return v; }
inline void ld_take(const long double& v) { (void)v; }
struct WithLong { int n; long double v; };
inline WithLong with_long;
