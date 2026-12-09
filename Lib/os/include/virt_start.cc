/* --- The Kairo Project ------------------- Lib/os/include/virt_start.cc --- *
 *
 *   The start code of an aarch64 or riscv64 program with no OS on QEMU's
 *   virt board, between the image's own start (Linker/API/Flavor/Image.k,
 *   --image=virt: FP on, the stack, the call) and main:
 *
 *     1. the fault vectors (virt_rt.c);
 *     2. the heap: StaticHeap gets the memory nodes of the device tree, cut
 *        to what lies above the image, minus the tree itself. The tree is
 *        the one the loader passes (x0 on aarch64 from a loader that passes
 *        one, a1 on riscv64), else, on aarch64, the one QEMU puts at the
 *        base of RAM for a bare-metal image. With no tree the heap is the
 *        static buffer alone;
 *        The tree's /cpus timebase-frequency is the counter's rate
 *        (riscv64's time CSR; aarch64 reads CNTFRQ_EL0 itself);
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

extern "C" {
bool kairo_static_heap_add_region(unsigned char *ptr, size_t len) noexcept;
void os_virt_faults_install(void) noexcept;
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

constexpr uint32_t FDT_MAGIC      = 0xD00DFEED;
constexpr uint32_t FDT_BEGIN_NODE = 1;
constexpr uint32_t FDT_END_NODE   = 2;
constexpr uint32_t FDT_PROP       = 3;
constexpr uint32_t FDT_NOP        = 4;

/* RAM's base on the board, where QEMU puts the tree for a bare-metal image */
#if defined(__aarch64__)
constexpr uintptr_t RAM_BASE = 0x40000000;
#endif

/* the tree is big-endian */
uint32_t be32(uintptr_t at) {
    const unsigned char *p = reinterpret_cast<const unsigned char *>(at);
    return static_cast<uint32_t>(p[0]) << 24 | static_cast<uint32_t>(p[1]) << 16 | static_cast<uint32_t>(p[2]) << 8 | p[3];
}

uint64_t cells(uintptr_t at, uint32_t n) {
    uint64_t v = 0;
    for (uint32_t i = 0; i < n; ++i) {
        v = v << 32 | be32(at + 4 * i);
    }
    return v;
}

bool same(const char *a, const char *b) {
    while (*a && *a == *b) {
        ++a;
        ++b;
    }
    return *a == *b;
}

/* `name` is `memory` or `memory@<address>` */
bool memory_node(const char *name) {
    const char *m = "memory";
    while (*m && *name == *m) {
        ++m;
        ++name;
    }
    return !*m && (!*name || *name == '@');
}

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

/* The memory nodes under the root: `reg` is (address, size) pairs of the
 * root's #address-cells and #size-cells, which come before any child node
 * (the tree's rule for properties). Each range above the image goes to the
 * heap, minus the tree, which may sit in it. /cpus's timebase-frequency (one
 * or two cells) goes to the scheduler and sys's clock. */
void heap_from(uintptr_t fdt) {
    if (be32(fdt) != FDT_MAGIC) {
        return;
    }
    uint32_t  total   = be32(fdt + 4);
    uintptr_t structs = fdt + be32(fdt + 8);
    uintptr_t strings = fdt + be32(fdt + 12);
    uintptr_t end     = structs + be32(fdt + 36);
    uint64_t  floor   = reinterpret_cast<uintptr_t>(_end);

    uint32_t addr_cells = 2, size_cells = 1;
    int      depth  = 0;
    bool     memory = false;
    bool     cpus   = false;
    for (uintptr_t p = structs; p < end;) {
        uint32_t tok = be32(p);
        p += 4;
        if (tok == FDT_BEGIN_NODE) {
            const char *name = reinterpret_cast<const char *>(p);
            size_t      n    = 0;
            while (name[n]) {
                ++n;
            }
            p += (n + 4) & ~static_cast<uintptr_t>(3);
            ++depth;
            memory = depth == 2 && memory_node(name);
            cpus   = depth == 2 && same(name, "cpus");
        } else if (tok == FDT_END_NODE) {
            --depth;
            memory = false;
            cpus   = false;
        } else if (tok == FDT_PROP) {
            uint32_t    len  = be32(p);
            const char *name = reinterpret_cast<const char *>(strings + be32(p + 4));
            uintptr_t   val  = p + 8;
            p                = val + ((len + 3) & ~3u);
            if (depth == 1 && same(name, "#address-cells")) {
                addr_cells = be32(val);
            } else if (depth == 1 && same(name, "#size-cells")) {
                size_cells = be32(val);
            } else if (cpus && same(name, "timebase-frequency") && (len == 4 || len == 8)) {
                os_thread_set_counter_hz(cells(val, len / 4));
            } else if (memory && same(name, "reg") && addr_cells && addr_cells <= 2 && size_cells <= 2) {
                uint32_t step = 4 * (addr_cells + size_cells);
                for (uintptr_t r = val; r + step <= val + len; r += step) {
                    uint64_t lo = cells(r, addr_cells);
                    uint64_t hi = lo + cells(r + 4 * addr_cells, size_cells);
                    give(lo < floor ? floor : lo, hi, fdt, fdt + total);
                }
            }
        } else if (tok != FDT_NOP) {
            break;
        }
    }
}

} // namespace

/* a0, a1: x0 and x1 on aarch64, a0 (the hart) and a1 on riscv64, as the
 * loader left them. */
extern "C" [[noreturn]] void os_virt_start(uintptr_t a0, uintptr_t a1) noexcept {
    os_virt_faults_install();
#if defined(__aarch64__)
    (void)a1;
    heap_from(a0 && be32(a0) == FDT_MAGIC ? a0 : RAM_BASE);
#else
    (void)a0;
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
