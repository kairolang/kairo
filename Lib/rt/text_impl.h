/* --- The Kairo Project ---------------------------- Lib/rt/text_impl.h --- */
/*
 *   The one text writer and the one number writer of panic_sites.c and
 *   check_fail.c. Both files compile with no C library and on targets with
 *   no divide instruction, so nothing here may turn into a call: no memcpy,
 *   no strlen, no division helper.
 *
 *   n is the length of the text so far, and each writer returns it with its
 *   own added. What would lie at cap or beyond is counted, not written, so a
 *   caller sizes a text with cap 0 and a null o.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */

#pragma once

typedef __SIZE_TYPE__ kairo_rt_size;

/* reads no more of s than it writes */
static inline kairo_rt_size kairo_rt_text_put_(char *o, kairo_rt_size cap, kairo_rt_size n, const char *s, kairo_rt_size len) {
    for (kairo_rt_size i = 0; i < len && n + i < cap; ++i) {
        o[n + i] = s[i];
    }

    return n + len;
}

static inline kairo_rt_size kairo_rt_text_str_(char *o, kairo_rt_size cap, kairo_rt_size n, const char *s) {
    for (; *s; ++s) {
        n = kairo_rt_text_put_(o, cap, n, s, 1);
    }

    return n;
}

/* decimal, by subtracting powers of ten */
static inline kairo_rt_size kairo_rt_text_num_(char *o, kairo_rt_size cap, kairo_rt_size n, kairo_rt_size v) {
    kairo_rt_size pw[20];
    int           np = 0;
    kairo_rt_size q  = 1;
    pw[np++]         = 1;
    while (q <= (kairo_rt_size)-1 / 10 && q * 10 <= v) {
        q *= 10;
        pw[np++] = q;
    }

    while (np > 0) {
        kairo_rt_size w = pw[--np];
        char          c = '0';
        while (v >= w) {
            v -= w;
            ++c;
        }

        n = kairo_rt_text_put_(o, cap, n, &c, 1);
    }

    return n;
}
