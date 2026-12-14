#pragma once
/* Which level this header is read at, by the target's feature macros. */
#if defined(__AVX2__)
#define LEVEL_AVX2 1
#elif defined(__SSE4_2__)
#define LEVEL_SSE42 1
#endif
