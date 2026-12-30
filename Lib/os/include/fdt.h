/* --- The Kairo Project -------------------------- Lib/os/include/fdt.h --- *
 *
 *   A walk over a flattened device tree (the big-endian blob a loader or
 *   UEFI's configuration table hands over), for the start code of QEMU's
 *   virt board and the scheduler's core discovery on aarch64 and riscv64.
 *   Header-only and C or C++: every function is static inline. The
 *   counter's rate from /cpus is fdt_hz.h's, on top of the walk.
 *
 *   os_fdt_walk calls fn once per property, in the tree's order, and once
 *   with prop == 0 when a node ends. names[d] is the name of the node at
 *   depth d (1 is the root, whose name is empty), up to OS_FDT_DEPTH; a
 *   node's properties come before its children (the format's rule). A
 *   nonzero return from fn ends the walk.
 *
 *   The blob is data from outside the image, so nothing is read before the
 *   header says it fits: magic, version, and the structure and strings
 *   blocks inside the stated total size, and every token, name and value
 *   inside its block. The walk stops at anything else, as at the tree's
 *   end.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_FDT_H
#define KAIRO_OS_FDT_H

#include <stddef.h>
#include <stdint.h>

#define OS_FDT_DEPTH      8
#define OS_FDT_MAGIC      0xD00DFEEDu
#define OS_FDT_BEGIN_NODE 1u
#define OS_FDT_END_NODE   2u
#define OS_FDT_PROP       3u
#define OS_FDT_NOP        4u

struct os_fdt_at {
    int                  depth;
    const char          *names[OS_FDT_DEPTH + 1];
    const char          *prop; /* 0 at the node's end */
    const unsigned char *val;
    uint32_t             len;
};

/* the tree is big-endian */
static inline uint32_t os_fdt_be32(const unsigned char *p) {
    return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3];
}

/* The header's claim holds: magic, a version that has the structure block's
 * size (17), both blocks 4-byte aligned (the strings block needs none) and
 * inside totalsize. 0 when not, else the blocks. */
static inline int os_fdt_blocks(const void *fdt, const unsigned char **structs, const unsigned char **struct_end,
                                const unsigned char **strings, const unsigned char **strings_end) {
    const unsigned char *h = (const unsigned char *)fdt;
    if (!h || os_fdt_be32(h) != OS_FDT_MAGIC) {
        return 0;
    }
    uint64_t total = os_fdt_be32(h + 4), so = os_fdt_be32(h + 8), to = os_fdt_be32(h + 12);
    uint64_t ss = os_fdt_be32(h + 36), ts = os_fdt_be32(h + 32);
    if (total < 40 || os_fdt_be32(h + 20) < 17 || os_fdt_be32(h + 24) > 17 || so % 4 || so > total || ss > total - so
        || to > total || ts > total - to) {
        return 0;
    }
    *structs     = h + so;
    *struct_end  = h + so + ss;
    *strings     = h + to;
    *strings_end = h + to + ts;
    return 1;
}

/* the header is sound, and its blocks lie inside the blob */
static inline int os_fdt_ok(const void *fdt) {
    const unsigned char *a, *b, *c, *d;
    return os_fdt_blocks(fdt, &a, &b, &c, &d);
}

/* the blob's total size; only after os_fdt_ok */
static inline uint32_t os_fdt_size(const void *fdt) { return os_fdt_be32((const unsigned char *)fdt + 4); }

typedef int (*os_fdt_fn)(void *ctx, const struct os_fdt_at *at);

/* n big-endian cells (n <= 2) */
static inline uint64_t os_fdt_cells(const unsigned char *p, uint32_t n) {
    uint64_t v = 0;
    for (uint32_t i = 0; i < n; ++i) {
        v = v << 32 | os_fdt_be32(p + 4 * i);
    }
    return v;
}

static inline int os_fdt_same(const char *a, const char *b) {
    while (*a && *a == *b) {
        ++a;
        ++b;
    }
    return *a == *b;
}

/* `name` is `base` or `base@<unit>` */
static inline int os_fdt_named(const char *name, const char *base) {
    while (*base && *name == *base) {
        ++base;
        ++name;
    }
    return !*base && (!*name || *name == '@');
}

/* Whether a string-list property (compatible) holds `s`. */
static inline int os_fdt_has(const struct os_fdt_at *at, const char *s) {
    const char *p = (const char *)at->val, *end = p + at->len;
    while (p < end) {
        if (os_fdt_same(p, s)) {
            return 1;
        }
        while (p < end && *p) {
            ++p;
        }
        ++p;
    }
    return 0;
}

/* The tree a virt board's start code got in (a0, a1): a1 on riscv64 (a0 is
 * the hart); on aarch64 a0 when a loader passed one there, else the one QEMU
 * puts at RAM's base for a bare-metal image. Check it with os_fdt_ok. */
static inline uintptr_t os_fdt_of_virt(uintptr_t a0, uintptr_t a1) {
#if defined(__aarch64__)
    (void)a1;
    return os_fdt_ok((const void *)a0) ? a0 : (uintptr_t)0x40000000;
#else
    (void)a0;
    return a1;
#endif
}

/* the length of the string at `s`, whose terminator lies before `end`;
 * -1 when it does not */
static inline ptrdiff_t os_fdt_strlen(const unsigned char *s, const unsigned char *end) {
    for (const unsigned char *p = s; p < end; ++p) {
        if (!*p) {
            return p - s;
        }
    }
    return -1;
}

static inline void os_fdt_walk(const void *fdt, os_fdt_fn fn, void *ctx) {
    const unsigned char *p, *end, *strings, *strings_end;
    if (!os_fdt_blocks(fdt, &p, &end, &strings, &strings_end)) {
        return;
    }
    struct os_fdt_at at;
    at.depth = 0;
    for (int i = 0; i <= OS_FDT_DEPTH; ++i) {
        at.names[i] = "";
    }
    while (end - p >= 4) {
        uint32_t tok = os_fdt_be32(p);
        p += 4;
        if (tok == OS_FDT_BEGIN_NODE) {
            const char *name = (const char *)p;
            ptrdiff_t   n    = os_fdt_strlen(p, end);
            /* the name, its terminator, then padding to a word */
            size_t step = n < 0 ? 0 : ((size_t)n + 4) & ~(size_t)3;
            if (n < 0 || step > (size_t)(end - p)) {
                return;
            }
            p += step;
            ++at.depth;
            if (at.depth <= OS_FDT_DEPTH) {
                at.names[at.depth] = name;
            }
        } else if (tok == OS_FDT_END_NODE) {
            if (at.depth <= 0) {
                return;
            }
            at.prop = 0;
            at.val  = 0;
            at.len  = 0;
            if (at.depth <= OS_FDT_DEPTH && fn(ctx, &at)) {
                return;
            }
            if (--at.depth == 0) {
                return; /* the root ended */
            }
        } else if (tok == OS_FDT_PROP) {
            if (end - p < 8) {
                return;
            }
            uint32_t             len = os_fdt_be32(p), off = os_fdt_be32(p + 4);
            const unsigned char *val = p + 8;
            if (len > (size_t)(end - val) || off >= (size_t)(strings_end - strings)
                || os_fdt_strlen(strings + off, strings_end) < 0) {
                return;
            }
            at.len  = len;
            at.prop = (const char *)(strings + off);
            at.val  = val;
            if (at.depth <= OS_FDT_DEPTH && fn(ctx, &at)) {
                return;
            }
            /* the value's padding may run past the block's last word only
             * in a malformed tree */
            size_t step = ((size_t)len + 3) & ~(size_t)3;
            if (step > (size_t)(end - val)) {
                return;
            }
            p = val + step;
        } else if (tok != OS_FDT_NOP) {
            return; /* FDT_END, or damage */
        }
    }
}

#endif
