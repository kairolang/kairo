/* --- The Kairo Project -------------------- Lib/os/include/x86_hz.h --- *
 *
 *   The time-stamp counter's rate on x86 with no OS: CPUID's word for it,
 *   else measured over 10 ms against PIT channel 2, then on a bare machine
 *   (32 and 64-bit code with no firmware) the HPET and the ACPI PM timer.
 *   thread_rt.c's os_thread_measure_hz puts UEFI's Stall between CPUID and
 *   the timers; a program with no scheduler (16-bit code, --freestanding)
 *   calls os_x86_measure_hz through os::arch::thread.
 *
 *   Static inline, in a header: an image gets the code only where it times
 *   the counter (a boot sector has 510 bytes, and images are linked without
 *   section garbage collection). 64-bit quotients go through os_x86_div,
 *   32-bit divides only: 32-bit and 16-bit code has no libgcc helper unless
 *   the image links compiler-rt.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

#if defined(__x86_64__) || defined(__i386__)

#include <stddef.h>
#include <stdint.h>

static inline void os_x86_hz_outb(uint16_t port, uint8_t v) { __asm__ volatile("outb %0, %1" ::"a"(v), "Nd"(port)); }
static inline uint8_t os_x86_hz_inb(uint16_t port) {
    uint8_t v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/* n / d with two 32-bit divides (the quotient of each fits: the remainder
 * is below d) */
static inline uint64_t os_x86_div(uint64_t n, uint32_t d) {
#if defined(__x86_64__)
    return n / d;
#else
    uint32_t hi = (uint32_t)(n >> 32), lo = (uint32_t)n, qh = hi / d, r = hi % d, ql;
    __asm__("divl %4" : "=a"(ql), "=d"(r) : "a"(lo), "d"(r), "rm"(d));
    return (uint64_t)qh << 32 | ql;
#endif
}

static inline uint64_t os_x86_tsc(void) { return __builtin_ia32_rdtsc(); }

static inline uintptr_t os_x86_irq_off(void) {
    uintptr_t f;
#if defined(__x86_64__)
    __asm__ volatile("pushfq; popq %0; cli" : "=r"(f)::"memory");
#else
    __asm__ volatile("pushfl; popl %0; cli" : "=r"(f)::"memory");
#endif
    return f & 0x200;
}

static inline void os_x86_cpuid(uint32_t leaf, uint32_t sub, uint32_t r[4]) {
    __asm__ volatile("cpuid" : "=a"(r[0]), "=b"(r[1]), "=c"(r[2]), "=d"(r[3]) : "a"(leaf), "c"(sub));
}

/* What CPUID says the time-stamp counter runs at, for nothing: leaf 15h
 * (crystal * EBX / EAX), else 16h (the base frequency in MHz). 0 when
 * neither says it (QEMU's default processors). */
static inline uint64_t os_x86_hz_cpuid(void) {
    uint32_t r[4];
    os_x86_cpuid(0, 0, r);
    uint32_t top = r[0];
    if (top >= 0x15) {
        os_x86_cpuid(0x15, 0, r);
        if (r[0] && r[1] && r[2]) {
            return os_x86_div((uint64_t)r[2] * r[1], r[0]);
        }
    }
    if (top >= 0x16) {
        os_x86_cpuid(0x16, 0, r);
        if (r[0] & 0xFFFF) {
            return (uint64_t)(r[0] & 0xFFFF) * 1000000;
        }
    }
    return 0;
}

/* Starts PIT channel 2 counting `count` input clocks (1193182 Hz) down in
 * mode 0; os_pit2_done says when its output went high, which is N + 1
 * clocks after the load, so the wait is never short. 0 when no 8254
 * answers: its output is low right after a load, and a missing one reads
 * as all ones. */
static inline int os_pit2_start(uint16_t count) {
    if (os_x86_hz_inb(0x61) == 0xFF) {
        return 0;
    }
    os_x86_hz_outb(0x61, (uint8_t)((os_x86_hz_inb(0x61) & ~0x02) | 0x01)); /* gate on, speaker off */
    os_x86_hz_outb(0x43, 0xB0);                                      /* channel 2, both bytes, mode 0 */
    os_x86_hz_outb(0x42, (uint8_t)count);
    os_x86_hz_outb(0x42, (uint8_t)(count >> 8));
    return (os_x86_hz_inb(0x61) & 0x20) == 0;
}
static inline int os_pit2_done(void) { return (os_x86_hz_inb(0x61) & 0x20) != 0; }

/* Every wait on a timer below gives up after this many counter ticks: over
 * 0.4 s at 10 GHz for a 10 ms window, so a timer that is there but does
 * not count (an 8254 whose clock the chipset gates) costs a delay, never a
 * hang. */
#define OS_TIMER_BOUND (1ull << 32)

/* The counter over 10 ms of PIT channel 2; 0 without one that counts. */
static inline uint64_t os_x86_hz_pit(void) {
    uintptr_t f = os_x86_irq_off();
    uint64_t  hz = 0;
    if (os_pit2_start(11932)) {
        uint64_t t0 = os_x86_tsc(), t1;
        while (!os_pit2_done() && (t1 = os_x86_tsc()) - t0 < OS_TIMER_BOUND) {
        }
        t1 = os_x86_tsc();
        if (os_pit2_done()) {
            hz = os_x86_div((t1 - t0) * 1193182, 11932);
        }
    }
    if (f) {
        __asm__ volatile("sti" ::: "memory");
    }
    return hz;
}

#if defined(__ELF__) && !defined(__kairo_env_code16__)
/* ACPI's tables, read where firmware left them: the root pointer in the
 * first KiB of the EBDA or in 0xE0000 to 0xFFFFF (ACPI 5.2.5.1), on a
 * machine that runs with low memory mapped one to one. */
static inline int os_acpi_sum(const unsigned char *p, size_t n) {
    unsigned char c = 0;
    for (size_t i = 0; i < n; ++i) {
        c = (unsigned char)(c + p[i]);
    }
    return c == 0;
}

static inline const unsigned char *os_acpi_rsdp_in(uintptr_t lo, uintptr_t hi) {
    for (uintptr_t a = lo; a + 20 <= hi; a += 16) {
        const unsigned char *p = (const unsigned char *)a;
        if (!__builtin_memcmp(p, "RSD PTR ", 8) && os_acpi_sum(p, 20)) {
            return p;
        }
    }
    return 0;
}

static inline uint32_t os_ld32(const unsigned char *p) { uint32_t v; __builtin_memcpy(&v, p, 4); return v; }
static inline uint64_t os_ld64(const unsigned char *p) { uint64_t v; __builtin_memcpy(&v, p, 8); return v; }

/* The table with signature `sig`, through the XSDT where there is one; 0
 * when there is none or it lies beyond what a pointer reaches. */
static inline const unsigned char *os_acpi_table(const char *sig) {
    uintptr_t                 ebda = (uintptr_t)(*(volatile uint16_t *)0x40E) << 4;
    const unsigned char      *rsdp = ebda >= 0x80000 && ebda < 0xA0000 ? os_acpi_rsdp_in(ebda, ebda + 1024) : 0;
    if (!rsdp) {
        rsdp = os_acpi_rsdp_in(0xE0000, 0x100000);
    }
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

/* The counter over 10 ms of the HPET's main counter; 0 without one. */
static inline uint64_t os_hz_hpet(void) {
    const unsigned char *t = os_acpi_table("HPET");
    if (!t || os_ld32(t + 4) < 56 || t[40] != 0) { /* base in system memory */
        return 0;
    }
    uint64_t base = os_ld64(t + 44);
    if (!base || base > (uintptr_t)-1) {
        return 0;
    }
    volatile uint32_t *h      = (volatile uint32_t *)(uintptr_t)base;
    uint32_t           period = h[1]; /* femtoseconds per tick, at most 100 ns */
    if (!period || period > 100000000u) {
        return 0;
    }
    h[4] |= 1u; /* ENABLE_CNF: the main counter runs */
    uint32_t ticks = (uint32_t)os_x86_div(10000000000000ull, period);
    uint32_t c0    = h[60];
    uint64_t t0    = os_x86_tsc(), t1;
    uint32_t n;
    while ((n = h[60] - c0) < ticks) {
        if (os_x86_tsc() - t0 >= OS_TIMER_BOUND) {
            return 0;
        }
    }
    t1 = os_x86_tsc();
    /* (t1 - t0) ticks in n * period fs; in us that is n * period / 1e9 */
    uint64_t us = os_x86_div((uint64_t)n * period, 1000000000u);
    return us && us <= 0xFFFFFFFFu ? os_x86_div((t1 - t0) * 1000000, (uint32_t)us) : 0;
}

/* The counter over 10 ms of the ACPI power-management timer (3579545 Hz,
 * 24 or 32 bits wide, FADT); 0 without one. */
static inline uint64_t os_hz_pmtimer(void) {
    const unsigned char *f = os_acpi_table("FACP");
    if (!f) {
        return 0;
    }
    uint32_t len  = os_ld32(f + 4);
    uint64_t port = len >= 80 ? os_ld32(f + 76) : 0;
    if (len >= 220 && f[208] == 1 && os_ld64(f + 212)) { /* X_PM_TMR_BLK in I/O space */
        port = os_ld64(f + 212);
    }
    if (!port || port > 0xFFFF) {
        return 0;
    }
    uint32_t mask = len >= 116 && (os_ld32(f + 112) & (1u << 8)) ? 0xFFFFFFFFu : 0xFFFFFFu;
    uint32_t c0   = 0, n = 0;
    __asm__ volatile("inl %1, %0" : "=a"(c0) : "Nd"((uint16_t)port));
    uint64_t t0 = os_x86_tsc(), t1;
    while (n < 35795) {
        uint32_t c;
        __asm__ volatile("inl %1, %0" : "=a"(c) : "Nd"((uint16_t)port));
        n = (c - c0) & mask;
        if (os_x86_tsc() - t0 >= OS_TIMER_BOUND) {
            return 0;
        }
    }
    t1 = os_x86_tsc();
    return os_x86_div((t1 - t0) * 3579545, n);
}
#endif

/* The timers in turn, first that counts wins; 0 when none does. */
static inline uint64_t os_x86_hz_timers(void) {
    uint64_t hz = os_x86_hz_pit();
#if defined(__ELF__) && !defined(__kairo_env_code16__)
    if (!hz) {
        hz = os_hz_hpet();
    }
    if (!hz) {
        hz = os_hz_pmtimer();
    }
#endif
    return hz;
}

static inline uint64_t os_x86_measure_hz(void) {
    uint64_t hz = os_x86_hz_cpuid();
    return hz ? hz : os_x86_hz_timers();
}

#endif
