/* --- The Kairo Project -------------------- Lib/os/include/arch.hh --- *
 *
 *   The processor's own instructions that os::arch binds: the cycle and
 *   timer counters, CPUID, and the hardware random sources. Header-only
 *   C++, everything in namespace os::arch. No operating system is involved,
 *   so this header also serves a target that has none.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

/* No libc header: this file also serves a target that has no libc, and on
 * the hosted targets it must not be the first to reach libc's type guards. */
namespace os {
namespace arch {

using u32 = __UINT32_TYPE__;
using u64 = __UINT64_TYPE__;

#if defined(__x86_64__) || defined(__i386__)

/* The time-stamp counter. */
inline u64 rdtsc() { return __builtin_ia32_rdtsc(); }

/* CPUID leaf `leaf`, subleaf `sub`: eax, ebx, ecx, edx into out[0..3]. */
inline void cpuid(u32 leaf, u32 sub, u32 *out) {
    __asm__ volatile("cpuid" : "=a"(out[0]), "=b"(out[1]), "=c"(out[2]), "=d"(out[3]) : "a"(leaf), "c"(sub));
}

/* One RDRAND or RDSEED step. False: the source had nothing this time. The
 * target attribute lets the instruction be named whatever the build's CPU
 * baseline is; the caller checks CPUID before calling. */
__attribute__((target("rdrnd"))) inline bool rdrand(u64 *out) {
#if defined(__x86_64__)
    unsigned long long v = 0;
    int ok = __builtin_ia32_rdrand64_step(&v);
    *out = v;
    return ok != 0;
#else
    unsigned int lo = 0, hi = 0;
    int ok = __builtin_ia32_rdrand32_step(&lo) && __builtin_ia32_rdrand32_step(&hi);
    *out = (static_cast<u64>(hi) << 32) | lo;
    return ok != 0;
#endif
}

__attribute__((target("rdseed"))) inline bool rdseed(u64 *out) {
#if defined(__x86_64__)
    unsigned long long v = 0;
    int ok = __builtin_ia32_rdseed64_step(&v);
    *out = v;
    return ok != 0;
#else
    unsigned int lo = 0, hi = 0;
    int ok = __builtin_ia32_rdseed32_step(&lo) && __builtin_ia32_rdseed32_step(&hi);
    *out = (static_cast<u64>(hi) << 32) | lo;
    return ok != 0;
#endif
}

#elif defined(__aarch64__)

/* The virtual counter and its frequency in Hz. Both are readable at EL0. */
inline u64 counter() {
    u64 v;
    __asm__ volatile("mrs %0, cntvct_el0" : "=r"(v));
    return v;
}

inline u64 counter_hz() {
    u64 v;
    __asm__ volatile("mrs %0, cntfrq_el0" : "=r"(v));
    return v;
}

/* One RNDR read (FEAT_RNG). False: the source had nothing this time. The
 * register is named by its encoding so no -march flag is needed. */
inline bool rndr(u64 *out) {
    u64 v, nzcv;
    __asm__ volatile("mrs %0, s3_3_c2_c4_0\n\tmrs %1, nzcv" : "=r"(v), "=r"(nzcv) : : "cc");
    *out = v;
    return (nzcv & (1ull << 30)) == 0; /* Z set: failed */
}

#elif defined(__riscv)

/* The time CSR, in ticks of the platform's timebase. */
inline u64 counter() {
#if __riscv_xlen == 64
    u64 v;
    __asm__ volatile("rdtime %0" : "=r"(v));
    return v;
#else
    u32 lo, hi, hi2;
    do {
        __asm__ volatile("rdtimeh %0" : "=r"(hi));
        __asm__ volatile("rdtime %0" : "=r"(lo));
        __asm__ volatile("rdtimeh %0" : "=r"(hi2));
    } while (hi != hi2);
    return (static_cast<u64>(hi) << 32) | lo;
#endif
}

#elif defined(__wasm__)

/* Grows linear memory by `pages` pages of 64 KiB. The page count before the
 * call, or all ones when the memory cannot grow. */
inline u32 memory_grow(u32 pages) { return __builtin_wasm_memory_grow(0, pages); }

#if defined(__wasm_atomics__)
/* memory.atomic.wait32: sleeps while *addr == expected, at most `timeout_ns`
 * (negative: forever). 0 woken, 1 the value differed, 2 timed out. Traps on
 * the browser's main thread and on memory that is not shared. */
inline int wait32(u32 *addr, u32 expected, long long timeout_ns) {
    return __builtin_wasm_memory_atomic_wait32(reinterpret_cast<int *>(addr), static_cast<int>(expected), timeout_ns);
}

/* memory.atomic.notify: wakes at most `count` waiters; how many woke. */
inline u32 notify(u32 *addr, u32 count) {
    return __builtin_wasm_memory_atomic_notify(reinterpret_cast<int *>(addr), count);
}
#endif

#endif

/* A hint inside a spin loop: the core may slow down or let its sibling run.
 * Nothing on an architecture without such a hint. */
inline void pause() {
#if defined(__x86_64__) || defined(__i386__)
    __builtin_ia32_pause();
#elif defined(__aarch64__)
    /* isb, not yield: yield is a no-op on most cores, isb waits measurably */
    __asm__ volatile("isb sy" ::: "memory");
#elif defined(__riscv)
    /* the Zihintpause encoding, a plain fence hint on a core without it */
    __asm__ volatile(".insn i 0x0F, 0, x0, x0, 0x010");
#endif
}

} // namespace arch
} // namespace os
