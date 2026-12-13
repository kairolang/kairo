/* --- The Kairo Project ---------------------- Lib/os/include/fdt_hz.h --- *
 *
 *   The counter's rate from a flattened device tree: /cpus's
 *   timebase-frequency, one or two cells. RISC-V has no register that says
 *   how fast the time CSR runs; the tree is where the platform says it. QEMU's
 *   virt board start code (virt_start.cc) reads the tree its loader passes,
 *   and a UEFI image (uefi_rt.c) the one firmware lists in the system table's
 *   configuration tables.
 *
 *   fdt.h's walk reads the blob, and checks it as it goes: a blob that is
 *   not sound gives 0, the same as a tree with no rate.
 *
 *   Static inline, in a header, as x86_hz.h: C and C++ both include it.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#include "fdt.h"

static inline int os_fdt_hz_prop(void *ctx, const struct os_fdt_at *at) {
    if (at->prop && at->depth == 2 && os_fdt_same(at->names[2], "cpus") && (at->len == 4 || at->len == 8)
        && os_fdt_same(at->prop, "timebase-frequency")) {
        *(uint64_t *)ctx = os_fdt_cells(at->val, at->len / 4);
        return 1;
    }
    return 0;
}

/* /cpus's timebase-frequency in Hz; 0 when the blob is not sound or has none */
static inline uint64_t os_fdt_timebase_hz(const void *fdt) {
    uint64_t hz = 0;
    os_fdt_walk(fdt, os_fdt_hz_prop, &hz);
    return hz;
}
