// Fixture: the runtime's float formatter with an allocator that always fails, given the capacity FmtBuf passes. The
// text has to be printf's, so no digit may depend on an allocation.
#include "rt/fmt.h"

#include <math.h>
#include <stdio.h>
#include <string.h>

static int asked;

unsigned char *kairo_rt_fmt_alloc(size_t n) {
    (void)n;
    ++asked;
    return NULL;
}

void kairo_rt_fmt_free(unsigned char *p) { (void)p; }

static unsigned char out[8192];
static char          want[8192];
static int           bad;

// FmtBuf::float_cap_: the binary exponent's decimal places count for 'f' only
static size_t room(int prec, int exp, char conv) {
    int mag = exp < 0 ? -exp : exp;
    return (size_t)prec + 48 + (conv == 'f' ? (size_t)mag * 1233 / 4096 : 0);
}

static void f64_is_printf(double v, int prec, char conv) {
    char fmt[8] = { '%', '.', '*', conv, 0 };
    int  exp    = v == 0 ? -1023 : ilogb(v) < -1022 ? -1023 : ilogb(v);
    int  n      = kairo_rt_fmt_f64(out, room(prec, exp, conv), v, prec, (unsigned char)conv);
    int  m      = snprintf(want, sizeof want, fmt, prec, v);
    if (n != m || memcmp(out, want, (size_t)n) != 0) {
        printf("FAIL %a .%d%c: %d bytes, printf has %d\n", v, prec, conv, n, m);
        bad = 1;
    }
}

int main(void) {
    static const double values[] = { 1e300, 0x1.fffffffffffffp+1023, 0x1p418, 1.5, 9.9996, 0x1p-1022, 0x1p-1074 };
    static const int    precs[]  = { 0, 2, 126, 127, 128, 200, 1100 };
    for (size_t i = 0; i < sizeof values / sizeof *values; ++i) {
        for (size_t j = 0; j < sizeof precs / sizeof *precs; ++j) {
            f64_is_printf(values[i], precs[j], 'f');
            f64_is_printf(values[i], precs[j], 'e');
            f64_is_printf(values[i], precs[j], 'g');
        }
    }

    // the largest f128, and the smallest, whose first digit is 4965 places down
    int top = kairo_rt_fmt_f128(out, room(2, 16383, 'f'), 0x7ffeffffffffffffu, 0xffffffffffffffffu, 2, 'f');
    printf("f128 max: %d bytes, %.12s\n", top, (const char *)out);
    int low = kairo_rt_fmt_f128(out, room(4970, -16383, 'f'), 0, 1, 4970, 'f');
    printf("f128 min: %d bytes, %.6s\n", low, (const char *)out + low - 6);
    printf("allocations asked for: %d\n", asked);
    puts(bad ? "bad" : "ok");
    return bad;
}
