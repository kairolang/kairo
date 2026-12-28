/* Corpus for runtime_array_ffi_abi_run.k: the C side of each signature, the
 * array a pointer and nothing after it. */
#include "runtime_array_ffi_abi.h"

/* defined in Kairo */
int kfirst(size_t n, const int *a, int k);
void kdouble(size_t n, int *a);
int khalf(size_t n, const int *a, int k);

int csum(size_t n, const int *a, int k) {
    int s = 0;
    for (size_t i = 0; i < n; i++) s += a[i];
    return s * 1000 + k;
}

void cfill(size_t n, int *a) {
    for (size_t i = 0; i < n; i++) a[i] = (int)i;
}

int c_calls_kairo(void) {
    int v[4] = {1, 2, 3, 4};
    kdouble(2, v); /* {2, 4, 3, 4} */
    return kfirst(3, v, 5) * 10 + khalf(2, v, 1); /* 908, then v[2] + 1 */
}
