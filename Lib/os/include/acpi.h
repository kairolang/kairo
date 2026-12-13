/* --- The Kairo Project ------------------------- Lib/os/include/acpi.h --- *
 *
 *   ACPI's tables from a root pointer (RSDP), on a machine that maps them
 *   one to one: x86 finds the pointer in low memory (x86_hz.h), UEFI in the
 *   system table's configuration table (uefi_rt.c).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#include <stddef.h>
#include <stdint.h>

static inline int os_acpi_sum(const unsigned char *p, size_t n) {
    unsigned char c = 0;
    for (size_t i = 0; i < n; ++i) {
        c = (unsigned char)(c + p[i]);
    }
    return c == 0;
}

static inline uint32_t os_ld32(const unsigned char *p) { uint32_t v; __builtin_memcpy(&v, p, 4); return v; }
static inline uint64_t os_ld64(const unsigned char *p) { uint64_t v; __builtin_memcpy(&v, p, 8); return v; }

/* The table with signature `sig`, through the XSDT where there is one; 0
 * when there is none or it lies beyond what a pointer reaches. */
static inline const unsigned char *os_acpi_find(const unsigned char *rsdp, const char *sig) {
    if (!rsdp) {
        return 0;
    }
    int      x    = rsdp[15] >= 2 && os_ld32(rsdp + 20) >= 36 && os_ld64(rsdp + 24) != 0;
    uint64_t root = x ? os_ld64(rsdp + 24) : os_ld32(rsdp + 16);
    if (!root || root > (uintptr_t)-1) {
        return 0;
    }
    const unsigned char *t   = (const unsigned char *)(uintptr_t)root;
    uint32_t             len = os_ld32(t + 4), w = x ? 8 : 4;
    for (uint32_t at = 36; at + w <= len; at += w) {
        uint64_t e = x ? os_ld64(t + at) : os_ld32(t + at);
        if (!e || e > (uintptr_t)-1) {
            continue;
        }
        const unsigned char *h = (const unsigned char *)(uintptr_t)e;
        if (!__builtin_memcmp(h, sig, 4) && os_acpi_sum(h, os_ld32(h + 4))) {
            return h;
        }
    }
    return 0;
}

/* The MADT's next interrupt controller entry after offset *at (0 for the
 * first), advancing *at; 0 at the end, and at an entry shorter than 2 bytes
 * or past the table, which ends the walk. */
static inline const unsigned char *os_madt_next(const unsigned char *m, uint32_t *at) {
    uint32_t len = os_ld32(m + 4), a = *at ? *at : 44;
    if (a + 2 > len || m[a + 1] < 2 || a + m[a + 1] > len) {
        return 0;
    }
    *at = a + m[a + 1];
    return m + a;
}
