#pragma once
/* One function at every level, one only where the target has AVX2. */
void everywhere(void);
#ifdef __AVX2__
void only_avx2(void);
#endif
