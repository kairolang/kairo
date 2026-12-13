/* --- The Kairo Project ------------------- Lib/os/include/virt_start.cc --- *
 *
 *   The start code of an aarch64 or riscv64 program with no OS on QEMU's
 *   virt board, between the image's own start (Linker/API/Flavor/Image.k,
 *   --image=virt: FP on, the stack, the call) and main:
 *
 *     1. the trap vectors (armrv_trap.h, through virt_rt.c);
 *     2. the heap: StaticHeap gets the memory nodes of the device tree, cut
 *        to what lies above the image, minus the tree itself. The tree is
 *        the one the loader passes (x0 on aarch64 from a loader that passes
 *        one, a1 on riscv64), else, on aarch64, the one QEMU puts at the
 *        base of RAM for a bare-metal image. With no tree the heap is the
 *        static buffer alone;
 *        The tree's /cpus timebase-frequency is the counter's rate
 *        (riscv64's time CSR; aarch64 reads CNTFRQ_EL0 itself), found by
 *        fdt_hz.h as on UEFI, and the tree and riscv64's boot hart go to
 *        the scheduler, which starts the other cores from them
 *        (thread_rt.c);
 *     3. the main thread's thread-local storage (thread_rt.c);
 *     4. the static constructors (.init_array), since no loader runs them;
 *     5. main, every other thread stopped, and then the power off with
 *        main's status (virt_rt.c).
 *
 *   Linked when the entry is the default one. A program that names its own
 *   entry (--entry) gets none of this: its heap is the static buffer. Nor
 *   does a --freestanding one, which has no heap and enters at main.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

#include "fdt_hz.h"

extern "C" {
bool kairo_static_heap_add_region(unsigned char *ptr, size_t len) noexcept;
void os_trap_install(void) noexcept;
void os_thread_set_fdt(const void *fdt) noexcept;
void os_virt_set_uart(const void *fdt) noexcept;
void os_thread_set_boot_hart(uint64_t hart) noexcept;
void os_thread_boot(void) noexcept;
void os_thread_shutdown(void) noexcept;
void os_thread_set_counter_hz(uint64_t hz) noexcept;
[[noreturn]] void os_virt_off(int status) noexcept;
/* the program's main; C++ does not let code name `main` itself */
int os_virt_main(void) noexcept __asm__("main");
[[noreturn]] void os_virt_start(uintptr_t a0, uintptr_t a1) noexcept;

/* the end of the image, .bss and the stack included (the image script) */
extern char _end[];

typedef void (*os_virt_ctor)(void);
extern os_virt_ctor __init_array_start[] __attribute__((weak));
extern os_virt_ctor __init_array_end[] __attribute__((weak));
}

namespace {

/* RAM's base on the board, where QEMU puts the tree for a bare-metal image */
#if defined(__aarch64__)
constexpr uintptr_t RAM_BASE = 0x40000000;
#endif

/* [lo, hi) to the heap, minus [cut_lo, cut_hi) */
void give(uint64_t lo, uint64_t hi, uint64_t cut_lo, uint64_t cut_hi) {
    if (cut_lo < hi && cut_hi > lo) {
        give(lo, cut_lo, 0, 0);
        give(cut_hi, hi, 0, 0);
        return;
    }
    if (hi > lo) {
        kairo_static_heap_add_region(reinterpret_cast<unsigned char *>(static_cast<uintptr_t>(lo)), static_cast<size_t>(hi - lo));
    }
}

struct heap_walk {
    uint64_t fdt, total, floor;
    uint32_t addr_cells, size_cells;
};

/* The memory nodes under the root: `reg` is (address, size) pairs of the
 * root's #address-cells and #size-cells, which come before any child node.
 * Each range above the image goes to the heap, minus the tree, which may
 * sit in it. */
int heap_prop(void *ctx, const os_fdt_at *at) {
    heap_walk *w = static_cast<heap_walk *>(ctx);
    if (!at->prop) {
        return 0;
    }
    if (at->depth == 1 && os_fdt_same(at->prop, "#address-cells")) {
        w->addr_cells = os_fdt_be32(at->val);
    } else if (at->depth == 1 && os_fdt_same(at->prop, "#size-cells")) {
        w->size_cells = os_fdt_be32(at->val);
    } else if (at->depth == 2 && os_fdt_named(at->names[2], "memory") && os_fdt_same(at->prop, "reg") && w->addr_cells
               && w->addr_cells <= 2 && w->size_cells <= 2) {
        uint32_t step = 4 * (w->addr_cells + w->size_cells);
        for (uint32_t r = 0; r + step <= at->len; r += step) {
            uint64_t lo = os_fdt_cells(at->val + r, w->addr_cells);
            uint64_t hi = lo + os_fdt_cells(at->val + r + 4 * w->addr_cells, w->size_cells);
            give(lo < w->floor ? w->floor : lo, hi, w->fdt, w->fdt + w->total);
        }
    }
    return 0;
}

void heap_from(uintptr_t fdt) {
    const void *t = reinterpret_cast<const void *>(fdt);
    if (!os_fdt_ok(t)) {
        return;
    }
    /* /cpus's timebase-frequency to the scheduler and sys's clock */
    if (uint64_t hz = os_fdt_timebase_hz(t)) {
        os_thread_set_counter_hz(hz);
    }
    heap_walk w = {fdt, os_fdt_size(t), reinterpret_cast<uintptr_t>(_end), 2, 1};
    os_fdt_walk(t, heap_prop, &w);
    os_thread_set_fdt(t);
    os_virt_set_uart(t);
}

} // namespace

/* a0, a1: x0 and x1 on aarch64, a0 (the hart) and a1 on riscv64, as the
 * loader left them. */
extern "C" [[noreturn]] void os_virt_start(uintptr_t a0, uintptr_t a1) noexcept {
    os_trap_install();
#if defined(__aarch64__)
    (void)a1;
    heap_from(os_fdt_ok(reinterpret_cast<const void *>(a0)) ? a0 : RAM_BASE);
#else
    os_thread_set_boot_hart(a0);
    if (a1) {
        heap_from(a1);
    }
#endif
    os_thread_boot();
    if (__init_array_start) {
        for (os_virt_ctor *f = __init_array_start; f != __init_array_end; ++f) {
            (*f)();
        }
    }
    int status = os_virt_main();
    /* every other thread stops with main */
    os_thread_shutdown();
    os_virt_off(status);
}
