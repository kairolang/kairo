/* --- The Kairo Project --------------------------- Lib/rt/check_fail.c --- */
/*
 *   The failure paths of the checks the compiler inserts: a subscript out of
 *   bounds, a runtime array that cannot exist, and an assert whose message is
 *   known only at run time. Each builds its message and ends the program.
 *
 *   No header and no C library: the driver compiles this file for every
 *   target, with no OS and under the bare flags too, and links it lazily.
 *   Where the program ends is the driver's word:
 *
 *     KAIRO_RT_CRASH_HANDLER  the program's @handler(crash), with the message
 *     KAIRO_RT_CRASH_TRAPS    a trap: the image has no runtime to end a crash
 *     neither                 the runtime's crash entries (rt/crash.h), as
 *                             for a driver that passes neither
 *
 *   An assert ends with exit status 134, the others as kairo_rt_crash does.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */

#include "text_impl.h"

/* rt/crash.h's KAIRO_RT_CRASH_MAX, past which the runtime writes nothing.
 * 16-bit code has its statics and its stack in one 64 KiB segment. */
#if defined(__kairo_env_code16__)
#define KAIRO_RT_ASSERT_MAX 512
#else
#define KAIRO_RT_ASSERT_MAX 4096
#endif
#define KAIRO_RT_ASSERT_EXIT 134

#if defined(KAIRO_RT_CRASH_HANDLER)
__attribute__((noreturn)) void kairo_crash_handler(const unsigned char *msg, kairo_rt_size len, int code);
#elif !defined(KAIRO_RT_CRASH_TRAPS)
__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, kairo_rt_size len);
__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, kairo_rt_size len, int code);
#endif

__attribute__((noreturn, cold)) static void kairo_rt_check_die(const char *msg, kairo_rt_size len, _Bool asserted) {
#if defined(KAIRO_RT_CRASH_HANDLER)
    (void)asserted;
    kairo_crash_handler((const unsigned char *)msg, len, KAIRO_RT_ASSERT_EXIT);
#elif defined(KAIRO_RT_CRASH_TRAPS)
    (void)msg;
    (void)len;
    (void)asserted;
    __builtin_trap();
#else
    if (asserted) {
        kairo_rt_crash_exit((const unsigned char *)msg, len, KAIRO_RT_ASSERT_EXIT);
    }

    kairo_rt_crash((const unsigned char *)msg, len);
#endif
}

/* "<t0>[-]<x><t1><y><t2>": y is printed only when t1 is not empty */
__attribute__((noreturn, cold)) void kairo_rt_array_fail(const char *t0, kairo_rt_size x, _Bool neg, const char *t1,
                                                         kairo_rt_size y, const char *t2) {
    char          b[256];
    kairo_rt_size n = kairo_rt_text_str_(b, sizeof(b), 0, t0);
    if (neg) {
        n = kairo_rt_text_str_(b, sizeof(b), n, "-");
    }

    n = kairo_rt_text_num_(b, sizeof(b), n, x);
    n = kairo_rt_text_str_(b, sizeof(b), n, t1);
    if (*t1) {
        n = kairo_rt_text_num_(b, sizeof(b), n, y);
    }

    n = kairo_rt_text_str_(b, sizeof(b), n, t2);
    kairo_rt_check_die(b, n < sizeof(b) ? n : sizeof(b), 0);
}

/* i is the index as its own type converts to usize, so a negative one is
 * negated back here */
__attribute__((noreturn, cold)) void kairo_rt_index_fail(kairo_rt_size i, _Bool neg, kairo_rt_size n) {
    kairo_rt_array_fail("index ", neg ? 0 - i : i, neg, " is out of bounds for length ", n, "");
}

/* len * size, the byte count of a runtime array */
kairo_rt_size kairo_rt_array_bytes(kairo_rt_size len, kairo_rt_size size) {
    kairo_rt_size bytes;
    if (__builtin_mul_overflow(len, size, &bytes)) {
        kairo_rt_array_fail("array of ", len, 0, " elements of ", size, " bytes does not fit in memory");
    }

    return bytes;
}

/* Static, since a failing assert may have next to no stack left. The first
 * failure takes it for good: it never returns. */
static char          kairo_rt_assert_text[KAIRO_RT_ASSERT_MAX];
static unsigned char kairo_rt_assert_taken;

static _Bool kairo_rt_assert_take(void) {
#if __GCC_ATOMIC_CHAR_LOCK_FREE == 2
    return __atomic_exchange_n(&kairo_rt_assert_taken, 1, __ATOMIC_RELAXED) == 0;
#else
    /* no atomic exchange (Armv6-M), and no libatomic to supply one: on one
     * core an interrupt between the load and the store takes the text and
     * never comes back */
    if (*(volatile unsigned char *)&kairo_rt_assert_taken) {
        return 0;
    }

    *(volatile unsigned char *)&kairo_rt_assert_taken = 1;
    return 1;
#endif
}

/* "<at>: <msg>", cut at KAIRO_RT_ASSERT_MAX bytes in all. A later failure
 * (another thread, or a handler that fails an assert itself) reports at
 * alone and leaves the text to its owner. */
__attribute__((noreturn, cold)) void kairo_rt_assert_fail(const unsigned char *at, kairo_rt_size at_len,
                                                          const unsigned char *msg, kairo_rt_size msg_len) {
    if (at_len > KAIRO_RT_ASSERT_MAX) {
        at_len = KAIRO_RT_ASSERT_MAX;
    }

    /* no ": " for an empty message, nor where not one byte of it would fit */
    if (msg_len == 0 || at_len + 2 >= KAIRO_RT_ASSERT_MAX || !kairo_rt_assert_take()) {
        kairo_rt_check_die((const char *)at, at_len, 1);
    }

    if (msg_len > KAIRO_RT_ASSERT_MAX) {
        msg_len = KAIRO_RT_ASSERT_MAX;
    }

    char         *b = kairo_rt_assert_text;
    kairo_rt_size n = kairo_rt_text_put_(b, KAIRO_RT_ASSERT_MAX, 0, (const char *)at, at_len);
    n               = kairo_rt_text_str_(b, KAIRO_RT_ASSERT_MAX, n, ": ");
    n               = kairo_rt_text_put_(b, KAIRO_RT_ASSERT_MAX, n, (const char *)msg, msg_len);
    kairo_rt_check_die(b, n < KAIRO_RT_ASSERT_MAX ? n : KAIRO_RT_ASSERT_MAX, 1);
}
