/* --- The Kairo Project ------------------- Lib/os/include/board_uart.h --- *
 *
 *   The one polled UART writer, for a runtime with no console of its own:
 *   QEMU's virt board (virt_rt.c) and a UEFI image once boot services are
 *   gone (uefi_rt.c). The port is the one the firmware's tables name, ACPI's
 *   SPCR (os_uart_spcr) or the device tree (os_uart_fdt). A board's fixed
 *   address (os_uart_board) only on QEMU's virt boards with no tree, never
 *   under firmware, where nothing is known to be there:
 *
 *     aarch64      the PL011 at 0x09000000 (QEMU virt)
 *     riscv64      the NS16550 at 0x10000000 (QEMU virt)
 *     loongarch64  the NS16550 at 0x1fe001e0: UART0 of Loongson's 7A bridge,
 *                  and of QEMU's loongarch virt board
 *
 *   Each address is used one to one: the virt image runs with the MMU off,
 *   and UEFI firmware maps memory one to one. No setup: the firmware or
 *   QEMU left the port ready.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#include <stddef.h>
#include <stdint.h>

#include "acpi.h"
#include "fdt.h"

enum { OS_UART_NONE, OS_UART_PL011, OS_UART_16550 };

/* A PL011 (or an SBSA UART, its subset), or a 16550 whose registers are
 * `step` bytes apart. */
struct os_uart {
    uintptr_t base;
    int       kind;
    uint32_t  step;
};

static inline struct os_uart os_uart_board(void) {
    struct os_uart u = {0, OS_UART_NONE, 1};
#if defined(__aarch64__)
    u.base = 0x09000000u;
    u.kind = OS_UART_PL011;
#elif defined(__riscv)
    u.base = 0x10000000u;
    u.kind = OS_UART_16550;
#elif defined(__loongarch__)
    u.base = 0x1fe001e0u;
    u.kind = OS_UART_16550;
#endif
    return u;
}

static inline void os_uart_putc(const struct os_uart *u, unsigned char c) {
    if (u->kind == OS_UART_PL011) {
        volatile uint32_t *r = (volatile uint32_t *)u->base;
        while (r[0x18 / 4] & (1u << 5)) { /* FR.TXFF */
        }
        r[0] = c;
    } else if (u->kind == OS_UART_16550) {
        volatile uint8_t *r = (volatile uint8_t *)u->base;
        while (!(r[5 * u->step] & 0x20)) { /* LSR.THRE */
        }
        r[0] = c;
    }
}

/* `len` bytes, each newline preceded by a carriage return. */
static inline void os_uart_write(const struct os_uart *u, const unsigned char *msg, size_t len) {
    for (size_t i = 0; i < len; ++i) {
        if (msg[i] == '\n') {
            os_uart_putc(u, '\r');
        }
        os_uart_putc(u, msg[i]);
    }
}

/* SPCR's port, if in memory space: interface type 0x03 or 0x0E (PL011,
 * SBSA), 0x00, 0x01 or 0x12 (16550; the address's access size gives the
 * register stride); base address at 44. */
static inline int os_uart_spcr(const unsigned char *spcr, struct os_uart *u) {
    if (!spcr || os_ld32(spcr + 4) < 52 || spcr[40] != 0 || !os_ld64(spcr + 44)) {
        return 0;
    }
    uint8_t type = spcr[36];
    u->base      = (uintptr_t)os_ld64(spcr + 44);
    u->step      = spcr[43] == 3 ? 4 : 1;
    u->kind      = type == 0x03 || type == 0x0E                ? OS_UART_PL011
                   : type == 0x00 || type == 0x01 || type == 0x12 ? OS_UART_16550
                                                                 : OS_UART_NONE;
    return u->kind != OS_UART_NONE;
}

struct os_uart_walk {
    uint32_t       cells[OS_FDT_DEPTH + 1]; /* #address-cells a node gives its children */
    struct os_uart at;                      /* the node being read */
    const unsigned char *reg;
    struct os_uart      *out;
};

static int os_uart_prop(void *ctx, const struct os_fdt_at *at) {
    struct os_uart_walk *w = (struct os_uart_walk *)ctx;
    int                  d = at->depth;
    if (!at->prop) {
        uint32_t ac = d >= 2 ? w->cells[d - 1] : 2;
        if (w->at.kind && w->reg && ac >= 1 && ac <= 2) {
            w->at.base = (uintptr_t)os_fdt_cells(w->reg, ac);
            *w->out    = w->at;
            return 1;
        }
        w->at.kind = OS_UART_NONE;
        w->at.step = 1;
        w->reg     = 0;
        if (d <= OS_FDT_DEPTH) {
            w->cells[d] = 2;
        }
        return 0;
    }
    if (d > OS_FDT_DEPTH) {
        return 0;
    }
    if (os_fdt_same(at->prop, "#address-cells") && at->len >= 4) {
        w->cells[d] = os_fdt_be32(at->val);
    } else if (os_fdt_same(at->prop, "compatible")) {
        w->at.kind = os_fdt_has(at, "arm,pl011")                                  ? OS_UART_PL011
                     : os_fdt_has(at, "ns16550a") || os_fdt_has(at, "ns16550") ? OS_UART_16550
                                                                               : OS_UART_NONE;
    } else if (os_fdt_same(at->prop, "reg-shift") && at->len >= 4) {
        w->at.step = 1u << (os_fdt_be32(at->val) & 3);
    } else if (os_fdt_same(at->prop, "reg") && at->len >= 8) {
        w->reg = at->val;
    }
    return 0;
}

/* The device tree's first arm,pl011 or ns16550(a) node. */
static inline int os_uart_fdt(const void *fdt, struct os_uart *u) {
    struct os_uart_walk w;
    for (int i = 0; i <= OS_FDT_DEPTH; ++i) {
        w.cells[i] = 2;
    }
    w.at.base = 0;
    w.at.kind = OS_UART_NONE;
    w.at.step = 1;
    w.reg     = 0;
    w.out     = u;
    u->kind   = OS_UART_NONE;
    os_fdt_walk(fdt, os_uart_prop, &w);
    return u->kind != OS_UART_NONE;
}
