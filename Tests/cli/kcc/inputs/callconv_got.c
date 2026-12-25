// Calls of functions with a calling convention of their own, for
// kcc_callconv_got.k.
#define MOST __attribute__((preserve_most))
#define ALL __attribute__((preserve_all))
#define NONE __attribute__((preserve_none))
#define HIDDEN __attribute__((visibility("hidden")))

MOST long most(long);
ALL long all(long);
NONE long none(long, long, long, long, long, long, long, long, long, long, long, long);
HIDDEN MOST long hidden_most(long);
long plain(long);

long each(long n) {
    long r = most(n) + all(n);
    r += none(n, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12);
    r += hidden_most(n);
    return r + plain(n);
}

typedef MOST long (*most_fn)(long);
most_fn address(void) { return most; }

// Twelve words leave x86-64 no register for the target of a tail call.
typedef NONE long (*none_fn)(long, long, long, long, long, long, long, long, long, long, long, long);

// The optimizer finds the target of this one.
NONE long through(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k, long l) {
    none_fn to = none;
    return to(l, a, b, c, d, e, f, g, h, i, j, k);
}

#ifdef VALUE
// Nobody finds the target of this one.
none_fn unknown;
NONE long value(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k, long l) {
    return unknown(l, a, b, c, d, e, f, g, h, i, j, k);
}
#endif

// The arguments past a variadic function's named ones take registers too.
NONE long variadic(long a, ...);
NONE long spread(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k, long l) {
    return variadic(l, a, b, c, d, e, f, g, h, i, j, k);
}

// Eleven leave one.
NONE long eleven_words(long, long, long, long, long, long, long, long, long, long, long);
NONE long tail(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k) {
    return eleven_words(k, a, b, c, d, e, f, g, h, i, j);
}

NONE long forward(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k, long l) {
    return none(l, a, b, c, d, e, f, g, h, i, j, k);
}

#ifdef MUST
NONE long must(long a, long b, long c, long d, long e, long f, long g, long h, long i, long j, long k, long l) {
    __attribute__((musttail)) return none(l, a, b, c, d, e, f, g, h, i, j, k);
}
#endif
