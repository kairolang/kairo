/* --- The Kairo Project ---------------------- Lib/os/include/fdt_hz.h --- *
 *
 *   The counter's rate from a flattened device tree: /cpus's
 *   timebase-frequency, one or two cells. RISC-V has no register that says
 *   how fast the time CSR runs; the tree is where the platform says it. QEMU's
 *   virt board start code (virt_start.cc) reads the tree its loader passes,
 *   and a UEFI image (uefi_rt.c) the one firmware lists in the system table's
 *   configuration tables.
 *
 *   The blob is data from outside the image, so nothing is read before the
 *   header says it fits: magic, version, and the structure and strings blocks
 *   inside the stated total size, and every token, name and value inside its
 *   block. Anything else gives 0, the same as a tree with no rate.
 *
 *   Static inline, in a header, as x86_hz.h: C and C++ both include it.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#include <stddef.h>
#include <stdint.h>

#define OS_FDT_MAGIC      0xD00DFEEDu
#define OS_FDT_BEGIN_NODE 1u
#define OS_FDT_END_NODE   2u
#define OS_FDT_PROP       3u
#define OS_FDT_NOP        4u

/* the tree is big-endian */
static inline uint32_t os_fdt_be32(const unsigned char *p) { return (uint32_t)p[0] << 24 | (uint32_t)p[1] << 16 | (uint32_t)p[2] << 8 | p[3]; }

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
    if (total < 40 || os_fdt_be32(h + 20) < 17 || os_fdt_be32(h + 24) > 17 || so % 4 || so > total || ss > total - so || to > total ||
        ts > total - to) {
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

/* `s` up to its terminator, inside [s, limit), is exactly `lit` */
static inline int os_fdt_is(const unsigned char *s, const unsigned char *limit, const char *lit) {
    while (s < limit && *lit && *s == (unsigned char)*lit) {
        ++s;
        ++lit;
    }
    return s < limit && !*lit && !*s;
}

/* /cpus's timebase-frequency in Hz; 0 when the blob is not sound or has none */
static inline uint64_t os_fdt_timebase_hz(const void *fdt) {
    const unsigned char *p, *end, *strings, *strings_end;
    if (!os_fdt_blocks(fdt, &p, &end, &strings, &strings_end)) {
        return 0;
    }
    int depth = 0, cpus = 0;
    while (end - p >= 4) {
        uint32_t tok = os_fdt_be32(p);
        p += 4;
        if (tok == OS_FDT_BEGIN_NODE) {
            const unsigned char *name = p;
            while (p < end && *p) {
                ++p;
            }
            if (p == end) {
                return 0;
            }
            /* the name, its terminator, then padding to a word */
            p += 1;
            p += (4 - (size_t)(p - name) % 4) % 4;
            ++depth;
            cpus = depth == 2 && os_fdt_is(name, end, "cpus");
        } else if (tok == OS_FDT_END_NODE) {
            if (--depth <= 0) {
                return 0;
            }
            cpus = 0;
        } else if (tok == OS_FDT_PROP) {
            if (end - p < 8) {
                return 0;
            }
            uint32_t len = os_fdt_be32(p), nameoff = os_fdt_be32(p + 4);
            const unsigned char *val = p + 8;
            if (len > (size_t)(end - val) || nameoff >= (size_t)(strings_end - strings)) {
                return 0;
            }
            if (cpus && (len == 4 || len == 8) && os_fdt_is(strings + nameoff, strings_end, "timebase-frequency")) {
                uint64_t hz = os_fdt_be32(val);
                if (len == 8) {
                    hz = hz << 32 | os_fdt_be32(val + 4);
                }
                return hz;
            }
            /* the value's padding may run past the block's last word only
             * in a malformed tree */
            size_t step = ((size_t)len + 3) & ~(size_t)3;
            if (step > (size_t)(end - val)) {
                return 0;
            }
            p = val + step;
        } else if (tok != OS_FDT_NOP) {
            return 0;
        }
    }
    return 0;
}
