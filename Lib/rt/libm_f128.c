/* --- The Kairo Project ------------------------ Lib/rt/libm_f128.c --- */
/*
 *   sqrtf128 and fmaf128, binary128 square root and fused multiply-add,
 *   for the C libraries that have no *f128 functions (musl, the BSDs,
 *   Darwin, mingw-w64, bionic). They are what a call to sqrtf128 /
 *   fmaf128 by name links to, and the libcalls the backend names for
 *   __float128's sqrt and fma where it uses the *f128 names.
 *
 *   Correctly rounded to nearest, ties to even, in any rounding mode; no
 *   exception flag is raised. An invalid operation (the root of a negative
 *   number, inf * 0, inf - inf) gives the quiet NaN 0x7fff8000...0; a NaN
 *   operand comes back quieted, payload kept. Integer arithmetic on 64-bit
 *   words only, so it needs no __int128 and no FPU.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */
#include <stdint.h>

/* glibc has had both since 2.26, but only on the architectures that have a
   binary128 libm (libm.abilist); 32-bit ARM and the rest keep ours. An
   architecture list, not __HAVE_FLOAT128: x86 sets it only under compiler
   version tests. */
#if defined(__SIZEOF_FLOAT128__) \
    && !(defined(__GLIBC__) && (__GLIBC__ > 2 || (__GLIBC__ == 2 && __GLIBC_MINOR__ >= 26)) \
         && (defined(__x86_64__) || defined(__i386__) || defined(__aarch64__) || defined(__riscv) \
             || defined(__loongarch__) || defined(__mips64) || defined(__s390__) || defined(__sparc__) \
             || defined(__alpha__) || (defined(__powerpc64__) && __BYTE_ORDER__ == __ORDER_LITTLE_ENDIAN__)))

typedef union {
    __float128 f;
    uint64_t   w[2];
} f128_bits;

#if defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__
#define F128_HI 0
#define F128_LO 1
#else
#define F128_HI 1
#define F128_LO 0
#endif

#define EXP_MASK  0x7fff
#define EXP_BIAS  16383
#define MANT_BITS 112
#define LSB_MIN   (-16494) /* the smallest subnormal is 2^-16494 */
#define NW        6        /* fma's work width: a 226-bit product << 128 plus a carry */

enum { CL_ZERO, CL_FINITE, CL_INF, CL_NAN };

/* x = m * 2^e with m's top bit at 112 (subnormals normalized) when finite */
typedef struct {
    int      sign, cls, e;
    uint64_t m[2];
} unpacked;

/* ---- words, least significant first ---------------------------------- */

static int clz64(uint64_t x) {
#if defined(__GNUC__) || defined(__clang__)
    return __builtin_clzll(x);
#else
    int n = 0;
    while (!(x >> 63)) { x <<= 1; ++n; }
    return n;
#endif
}

static int w_bitlen(const uint64_t *a, int n) {
    for (int i = n - 1; i >= 0; --i)
        if (a[i]) return i * 64 + 64 - clz64(a[i]);
    return 0;
}

static int w_bit(const uint64_t *a, int n, int i) {
    if (i < 0 || i >= n * 64) return 0;
    return (int)(a[i / 64] >> (i % 64) & 1);
}

/* whether any of bits [0, k) is set */
static int w_any_below(const uint64_t *a, int n, int k) {
    for (int i = 0; i < n && k > 0; ++i, k -= 64) {
        uint64_t mask = k >= 64 ? ~(uint64_t)0 : ((uint64_t)1 << k) - 1;
        if (a[i] & mask) return 1;
    }
    return 0;
}

static void w_shl(uint64_t *a, int n, int k) {
    int ws = k / 64, bs = k % 64;
    for (int i = n - 1; i >= 0; --i) {
        uint64_t v = i - ws >= 0 ? a[i - ws] << bs : 0;
        if (bs && i - ws - 1 >= 0) v |= a[i - ws - 1] >> (64 - bs);
        a[i] = v;
    }
}

static void w_shr(uint64_t *a, int n, int k) {
    int ws = k / 64, bs = k % 64;
    for (int i = 0; i < n; ++i) {
        uint64_t v = i + ws < n ? a[i + ws] >> bs : 0;
        if (bs && i + ws + 1 < n) v |= a[i + ws + 1] << (64 - bs);
        a[i] = v;
    }
}

/* shift right, ORing every bit shifted out into bit 0 (round to odd) */
static void w_shr_jam(uint64_t *a, int n, int k) {
    int lost = w_any_below(a, n, k);
    w_shr(a, n, k);
    a[0] |= (uint64_t)lost;
}

static void w_add(uint64_t *a, const uint64_t *b, int n) {
    uint64_t c = 0;
    for (int i = 0; i < n; ++i) {
        uint64_t t = a[i] + c;
        c          = t < c;
        a[i]       = t + b[i];
        c         += a[i] < t;
    }
}

static void w_sub(uint64_t *a, const uint64_t *b, int n) {
    uint64_t br = 0;
    for (int i = 0; i < n; ++i) {
        uint64_t t = a[i] - b[i];
        uint64_t o = a[i] < b[i];
        a[i]       = t - br;
        br         = o | (t < br);
    }
}

static int w_cmp(const uint64_t *a, const uint64_t *b, int n) {
    for (int i = n - 1; i >= 0; --i)
        if (a[i] != b[i]) return a[i] < b[i] ? -1 : 1;
    return 0;
}

static void mul64(uint64_t a, uint64_t b, uint64_t *hi, uint64_t *lo) {
    uint64_t a0 = a & 0xffffffff, a1 = a >> 32, b0 = b & 0xffffffff, b1 = b >> 32;
    uint64_t p00 = a0 * b0, p01 = a0 * b1, p10 = a1 * b0, p11 = a1 * b1;
    uint64_t mid = (p00 >> 32) + (p01 & 0xffffffff) + (p10 & 0xffffffff);
    *lo          = mid << 32 | (p00 & 0xffffffff);
    *hi          = p11 + (p01 >> 32) + (p10 >> 32) + (mid >> 32);
}

/* r[0..3] = a * b, two words each */
static void mul2(uint64_t *r, const uint64_t *a, const uint64_t *b) {
    r[0] = r[1] = r[2] = r[3] = 0;
    for (int i = 0; i < 2; ++i) {
        uint64_t carry = 0;
        for (int j = 0; j < 2; ++j) {
            uint64_t hi, lo;
            mul64(a[i], b[j], &hi, &lo);
            uint64_t t = r[i + j] + lo;
            hi        += t < lo;
            r[i + j]   = t + carry;
            hi        += r[i + j] < t;
            carry      = hi;
        }
        r[i + 2] = carry;
    }
}

/* ---- encodings ------------------------------------------------------- */

static __float128 make(uint64_t hi, uint64_t lo) {
    f128_bits b;
    b.w[F128_HI] = hi;
    b.w[F128_LO] = lo;
    return b.f;
}

static __float128 zero(int sign) { return make((uint64_t)sign << 63, 0); }
static __float128 inf(int sign) { return make((uint64_t)sign << 63 | (uint64_t)EXP_MASK << 48, 0); }
static __float128 default_nan(void) { return make((uint64_t)EXP_MASK << 48 | (uint64_t)1 << 47, 0); }

static __float128 quiet(__float128 x) {
    f128_bits b;
    b.f           = x;
    b.w[F128_HI] |= (uint64_t)1 << 47;
    return b.f;
}

static void unpack(__float128 x, unpacked *u) {
    f128_bits b;
    b.f         = x;
    uint64_t hi = b.w[F128_HI];
    int      be = (int)(hi >> 48 & EXP_MASK);
    u->sign     = (int)(hi >> 63);
    u->m[1]     = hi & 0xffffffffffff;
    u->m[0]     = b.w[F128_LO];
    if (be == EXP_MASK) {
        u->cls = (u->m[0] | u->m[1]) ? CL_NAN : CL_INF;
    } else if (be == 0) {
        int t = w_bitlen(u->m, 2);
        u->cls = t ? CL_FINITE : CL_ZERO;
        if (t) {
            w_shl(u->m, 2, MANT_BITS + 1 - t);
            u->e = LSB_MIN - (MANT_BITS + 1 - t);
        }
    } else {
        u->cls   = CL_FINITE;
        u->m[1] |= (uint64_t)1 << 48;
        u->e     = be - EXP_BIAS - MANT_BITS;
    }
}

/* Rounds r * 2^e to nearest even and encodes it. r is n words and is
 * consumed; its bit 0 may be a sticky bit, provided r has at least two bits
 * below the rounding point whenever it is not exact. */
static __float128 round_pack(int sign, uint64_t *r, int n, int e) {
    int t = w_bitlen(r, n);
    if (!t) return zero(sign);

    int lsb = e + t - 1 - MANT_BITS;
    if (lsb < LSB_MIN) lsb = LSB_MIN;
    int sh = lsb - e;
    if (sh > 0) {
        int rb = w_bit(r, n, sh - 1);
        int st = w_any_below(r, n, sh - 1);
        if (sh >= n * 64) {
            for (int i = 0; i < n; ++i) r[i] = 0;
        } else {
            w_shr(r, n, sh);
        }
        if (rb && (st || (r[0] & 1))) {
            uint64_t one[NW] = {1};
            w_add(r, one, n);
        }
    } else if (sh < 0) {
        w_shl(r, n, -sh); /* r has at most 113 bits here, so nothing is lost */
    }

    /* r < 2^114 now; 2^113 only from a carry out of the rounding */
    if (w_bitlen(r, n) > MANT_BITS + 1) {
        w_shr(r, n, 1);
        ++lsb;
    }
    if (w_bitlen(r, n) <= MANT_BITS) /* subnormal, lsb is LSB_MIN */
        return make((uint64_t)sign << 63 | r[1], r[0]);

    int biased = lsb + MANT_BITS + EXP_BIAS;
    if (biased >= EXP_MASK) return inf(sign);
    return make((uint64_t)sign << 63 | (uint64_t)biased << 48 | (r[1] & 0xffffffffffff), r[0]);
}

/* ---- the functions --------------------------------------------------- */

__attribute__((weak)) __float128 sqrtf128(__float128 x) {
    unpacked u;
    unpack(x, &u);
    if (u.cls == CL_NAN) return quiet(x);
    if (u.cls == CL_ZERO) return x; /* sqrt(-0) is -0 */
    if (u.sign) return default_nan();
    if (u.cls == CL_INF) return x;

    /* M = m * 2^k, k picked so e - k is even: 227 or 228 bits, so the root
     * has exactly 114, one more than the result keeps. Digit by digit, two
     * bits of M at a time; the remainder stays below 2^117. */
    int      k       = (u.e - 115) % 2 == 0 ? 115 : 114;
    uint64_t root[2] = {0, 0}, rem[2] = {0, 0};
    for (int p = 113; p >= 0; --p) {
        w_shl(rem, 2, 2);
        rem[0] |= (uint64_t)(w_bit(u.m, 2, 2 * p + 1 - k) << 1 | w_bit(u.m, 2, 2 * p - k));
        uint64_t trial[2] = {root[0], root[1]};
        w_shl(trial, 2, 2);
        trial[0] |= 1;
        w_shl(root, 2, 1);
        if (w_cmp(rem, trial, 2) >= 0) {
            w_sub(rem, trial, 2);
            root[0] |= 1;
        }
    }

    /* one more bit below the root carries the remainder as a sticky bit */
    uint64_t r[3] = {root[0], root[1], 0};
    w_shl(r, 3, 1);
    r[0] |= (uint64_t)(rem[0] || rem[1]);
    return round_pack(0, r, 3, (u.e - k) / 2 - 1);
}

__attribute__((weak)) __float128 fmaf128(__float128 a, __float128 b, __float128 c) {
    unpacked x, y, z;
    unpack(a, &x);
    unpack(b, &y);
    unpack(c, &z);
    if (x.cls == CL_NAN) return quiet(a);
    if (y.cls == CL_NAN) return quiet(b);
    if (z.cls == CL_NAN) return quiet(c);

    int sp = x.sign ^ y.sign;
    if (x.cls == CL_INF || y.cls == CL_INF) {
        if (x.cls == CL_ZERO || y.cls == CL_ZERO) return default_nan();
        if (z.cls == CL_INF && z.sign != sp) return default_nan();
        return inf(sp);
    }
    if (z.cls == CL_INF) return c;
    if (x.cls == CL_ZERO || y.cls == CL_ZERO) {
        /* an exact zero sum is -0 only when both addends are -0 */
        if (z.cls == CL_ZERO) return zero(sp & z.sign);
        return c;
    }

    uint64_t p[NW] = {0}, q[NW] = {0};
    mul2(p, x.m, y.m); /* in [2^224, 2^226) */
    int ep = x.e + y.e;
    if (z.cls == CL_ZERO) return round_pack(sp, p, NW, ep);

    q[0] = z.m[0];
    q[1] = z.m[1];
    w_shl(q, NW, 113); /* in [2^225, 2^226), like the product */
    int eq = z.e - 113;

    /* The addend with the larger exponent goes 128 bits up, the other is
     * aligned to it with jamming. Up to 128 bits apart that is exact; past
     * that the smaller is below 2^225 against at least 2^352, so its lost
     * bits only make the sticky bit. Both even before the jam, so the sum
     * or difference is the exact one rounded to odd at bit 0. */
    uint64_t *hi = p, *lo = q;
    int       ehi = ep, shi = sp, slo = z.sign, d = ep - eq;
    if (d < 0) {
        hi  = q;
        lo  = p;
        ehi = eq;
        shi = z.sign;
        slo = sp;
        d   = -d;
    }
    w_shl(hi, NW, 128);
    w_shl(lo, NW, 128);
    w_shr_jam(lo, NW, d > NW * 64 ? NW * 64 : d);

    if (shi == slo) {
        w_add(hi, lo, NW);
        return round_pack(shi, hi, NW, ehi - 128);
    }
    int cmp = w_cmp(hi, lo, NW);
    if (cmp == 0) return zero(0); /* exact cancellation: +0 to nearest */
    if (cmp > 0) {
        w_sub(hi, lo, NW);
        return round_pack(shi, hi, NW, ehi - 128);
    }
    w_sub(lo, hi, NW);
    return round_pack(slo, lo, NW, ehi - 128);
}

#endif
