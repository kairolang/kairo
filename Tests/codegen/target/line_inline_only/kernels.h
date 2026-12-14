#pragma once
/* Declared only where the target has AVX2, as a kernel header would. */
#ifdef __AVX2__
static inline float twice_avx2(float x) { return x + x; }
#endif
