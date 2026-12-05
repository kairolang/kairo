#pragma once
// `long double` is binary64 on arm64 Darwin and Windows and with MSVC: Kairo
// imports it as f64, as it imports `double`.
inline int pick(float) { return 3; }
inline int pick(double) { return 1; }
inline int pick(long double) { return 2; }
