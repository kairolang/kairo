#pragma once
#include <cfloat>
#include <limits>

inline double d_denorm(int, double x = 5e-324) { return x; }
inline double d_max(int, double x = DBL_MAX) { return x; }
inline double d_neg_zero(int, double x = -0.0) { return x; }
inline double d_tenth(int, double x = -0.1) { return x; }
inline float f_denorm(int, float x = 1.4e-45f) { return x; }
inline float f_lowest(int, float x = -FLT_MAX) { return x; }
inline double d_inf(int, double x = std::numeric_limits<double>::infinity()) { return x; }
inline double d_neg_inf(int, double x = -std::numeric_limits<double>::infinity()) { return x; }
inline double d_nan(int, double x = std::numeric_limits<double>::quiet_NaN()) { return x; }
inline float f_inf(int, float x = std::numeric_limits<float>::infinity()) { return x; }
inline long double l_tenth(int, long double x = 0.1L) { return x; }

inline bool same_bits(double a, double b) {
    return __builtin_bit_cast(unsigned long long, a) == __builtin_bit_cast(unsigned long long, b);
}
