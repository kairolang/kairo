/* The os layer's C library pieces with logic of their own (no RUN line;
 * Tests/os/legacy/libc_run.k): strtol's bases, signs, prefixes and
 * overflow, and memmove, memcpy and memset across word boundaries in both
 * directions. Returns the number of the first failed check, 0 when all
 * pass. */
#include <errno.h>
#include <stddef.h>
#include <stdlib.h>
#include <string.h>

static int same(const unsigned char *a, const unsigned char *b, size_t n) { return memcmp(a, b, n) == 0; }

int libc_checks(void) {
    char *end;
    if (strtol("  -42x", &end, 10) != -42 || *end != 'x') return 1;
    if (strtol("0x1F", &end, 0) != 31 || *end) return 2;
    if (strtol("017", &end, 0) != 15) return 3;
    if (strtol("zz", &end, 36) != 1295) return 4;
    if (strtol("+", &end, 10) != 0 || *end != '+') return 5;
    errno = 0;
    if (strtol("99999999999999999999999", &end, 10) != __LONG_MAX__ || errno != ERANGE) return 6;
    errno = 0;
    if (strtol("-99999999999999999999999", &end, 10) != -__LONG_MAX__ - 1L || errno != ERANGE) return 7;
    if (strtol("0x", &end, 16) != 0 || *end != 'x') return 8;
    if (getenv("PATH") != 0) return 9;

    unsigned char a[64], b[64];
    for (int i = 0; i < 64; ++i) a[i] = b[i] = (unsigned char)i;
    memmove(a + 3, a + 1, 40); /* forwards overlap: copy runs backwards */
    for (int i = 0; i < 40; ++i) if (a[3 + i] != b[1 + i]) return 10;
    for (int i = 0; i < 64; ++i) a[i] = (unsigned char)i;
    memmove(a + 1, a + 9, 50); /* backwards overlap */
    for (int i = 0; i < 50; ++i) if (a[1 + i] != b[9 + i]) return 11;
    for (int i = 0; i < 64; ++i) a[i] = (unsigned char)i;
    memset(a + 5, 0xAB, 37);
    for (int i = 0; i < 64; ++i) if (a[i] != ((i >= 5 && i < 42) ? 0xAB : i)) return 12;
    memcpy(a + 7, b + 2, 33);
    if (!same(a + 7, b + 2, 33)) return 13;
    return 0;
}
