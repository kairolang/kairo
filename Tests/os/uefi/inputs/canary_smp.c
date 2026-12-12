/* The buffer filler of canary_smp_program.k: a call the Kairo side cannot
 * see through, so every byte of each frame's buffer is written. */

#include <stddef.h>
#include <stdint.h>

uint64_t canary_fill(unsigned char *p, size_t n, unsigned v) {
    uint64_t s = 0;
    for (size_t i = 0; i < n; ++i) {
        p[i] = (unsigned char)(v + i);
        s += p[i];
    }
    return s;
}
