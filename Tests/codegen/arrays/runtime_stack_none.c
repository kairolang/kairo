/* Corpus for the runtime_*_run.k tests that need the heap-only path on a
 * hosted target: the program's own stack-limit hook, which knows no limit.
 * A strong definition replaces the OS layer's and the weak default every
 * Kairo object carries, so every runtime array of the program takes the
 * heap. */
#include <stdbool.h>
#include <stdint.h>

bool __kairo_stack_query(uintptr_t *low) {
    (void)low;
    return false;
}
