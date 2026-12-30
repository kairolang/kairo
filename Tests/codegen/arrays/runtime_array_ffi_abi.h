#ifndef KAIRO_RUNTIME_ARRAY_FFI_ABI_H
#define KAIRO_RUNTIME_ARRAY_FFI_ABI_H
#include <stddef.h>

int csum(size_t n, const int *a, int k);
void cfill(size_t n, int *a);
int c_calls_kairo(void);

#endif
