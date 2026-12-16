/* What the float environment does at main, by the results it gives; only
 * x86's x87 control word is read, since no result of SSE code shows it.
 * One probe serves every target. Returns the failed
 * checks as bits, 0 for IEEE's default (round to nearest even, subnormals
 * kept, exceptions masked). The volatiles keep the compiler from folding. */
#include <stddef.h>

void os_rt_say(const unsigned char *msg, size_t len);

unsigned float_env_deviation(void) {
    volatile double one = 1.0, half_ulp = 0x1p-53, tiny = 0x1p-1074, three = 3.0, zero = 0.0, one_and_half = 1.5;
    volatile float  ftiny = 0x1p-149f, fthree = 3.0f;
    unsigned        bad = 0;

    /* a tie goes to the even neighbour */
    volatile double r = one + half_ulp;
    if (r != 1.0) {
        bad |= 1;
    }
    /* one and a half half-ulps is past the tie: up, whatever the direction of a tie */
    volatile double h = half_ulp * one_and_half;
    r                 = one + h;
    if (r != 1.0 + 0x1p-52) {
        bad |= 2;
    }
    /* subnormals are kept, as operands and as results */
    volatile double s = tiny * three;
    if (s != 0x1.8p-1073) {
        bad |= 4;
    }
    volatile float fs = ftiny * fthree;
    if (fs != 0x1.8p-148f) {
        bad |= 8;
    }
    /* a masked divide by zero is an infinity, not a trap */
    volatile double q = one / zero;
    if (!(q > 1e308)) {
        bad |= 16;
    }
#if defined(__x86_64__) || defined(__i386__)
    /* x87: 64 mantissa bits, nearest, all masked (UEFI on IA-32 hands over 0x027F, 53 bits) */
    unsigned short cw;
    __asm__ volatile("fnstcw %0" : "=m"(cw));
    if (cw != 0x037F) {
        bad |= 32;
    }
#endif
    return bad;
}

static void say(const char *s) {
    size_t n = 0;
    while (s[n]) {
        ++n;
    }
    os_rt_say((const unsigned char *)s, n);
}

void float_env_report(void) {
    unsigned bad = float_env_deviation();
    if (!bad) {
        say("float env: default\n");
        return;
    }
    char m[] = "float env: bad 00\n";
    m[15]    = (char)('0' + bad / 10);
    m[16]    = (char)('0' + bad % 10);
    say(m);
}
