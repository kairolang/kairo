// Corpus for runtime_array_ffi_kcc_run.k.
#include <stddef.h>

#include "words.k"

int main() {
    int v[3] = {1, 2, 3};
    words::kbump(3, v); // {2, 3, 4}
    int (*f)(size_t, const int *, int) = words::ksum; // the declared type
    return f(3, v, 7) == 907 && words::ksum(2, v, 1) == 501 ? 0 : 1;
}
