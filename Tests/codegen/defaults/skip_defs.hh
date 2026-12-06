/* Corpus for defaults/ffi_skip_const.k and ffi_skip_nonconst.k: C++ defaults
 * a named argument skips. Each function combines its arguments into one
 * number, so a wrong value in any slot changes the result. */
#pragma once

enum Color { Red = 1, Green = 2, Blue = 4 };
enum class Mode : unsigned char { Read = 3, Write = 5 };
constexpr int kBase = 7;
struct Lim {
    static constexpr long kMax = 1000;
};
constexpr int twice(int v) { return v * 2; }

inline long ints(int a = -3, long b = kBase, unsigned c = 9, long d = 0) {
    return a * 1000000L + b * 10000L + c * 100L + d;
}
inline double floats(double x = 0.75, float y = -2.5f, double z = 0) {
    return x * 100 + y * 10 + z;
}
inline int flags(bool on = true, Color c = Blue, Mode m = Mode::Write, int z = 0) {
    return (on ? 100 : 0) + (int)c * 10 + (int)m + z;
}
inline int ptrs(const int* p = nullptr, int z = 0) { return (p == nullptr ? 1 : 2) * 10 + z; }
inline long calls(int a = twice(4), long b = Lim::kMax, int z = 0) {
    return a * 10000L + b + z;
}

struct Box {
    int v;
    Box(int a = 2, int b = 3) : v(a * 10 + b) {}
    int get(int a = 4, int b = 5) const { return v * 100 + a * 10 + b; }
};

// C++ lets a later declaration add a default to an earlier parameter.
int later(int a, int b = 6);
int later(int a = 1, int b);
inline int later(int a, int b) { return a * 10 + b; }

// Two candidates: the defaulted one is the only viable one for `pick(b: 5)`.
inline int pick(int a = 1, int b = 2) { return 100 + a * 10 + b; }
inline int pick(long a, int b) { return 200; }

template <class T> struct Holder {
    int m(int a = 6, int b = 2) { return a * 10 + b; }
};

// Defaults that do not fold to a constant.
int counter();
inline int counter() { static int n = 0; return ++n; }
inline int nonconst(int a = counter(), int b = 0) { return a + b; }
inline int text(const char* s = "x", int b = 0) { return b; }
template <class T> int dep(T a, int b = sizeof(T), int c = 0) { return b + c; }
