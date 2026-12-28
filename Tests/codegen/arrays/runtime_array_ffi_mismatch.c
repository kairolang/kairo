/* Corpus for runtime_array_ffi_mismatch_fail.k: reached only when the call's
 * check does not run. */
#include <stddef.h>
#include <stdio.h>

int cmark(size_t n, const int *a, int k) {
    puts("called");
    return (int)n + k + (a != 0);
}
