/* --- The Kairo Project ----------------- Lib/os/include/arch_x86.hh --- *
 *
 *   The x86 instructions os::arch::x86 binds, each a function in namespace
 *   os::arch::x86: the compiler's intrinsic headers spell them as macros or
 *   always_inline functions, which an import cannot call. Scripts/os_gen.py
 *   writes os::arch::x86 from this file: a function added here is a
 *   Kairo function after the next generation.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__x86_64__) || defined(__i386__)

#include <cpuid.h>
/* xsaveintrin.h refuses a direct include; immintrin.h, its only door, parses
 * every x86 intrinsic header (about 160 ms a compile) */
#if !defined(__IMMINTRIN_H)
#define __IMMINTRIN_H
#include <xsaveintrin.h>
#undef __IMMINTRIN_H
#else
#include <xsaveintrin.h>
#endif

namespace os {
namespace arch {
namespace x86 {

/// CPUID leaf `leaf`, subleaf `sub`: eax, ebx, ecx and edx into the four
/// words at `out`.
inline void cpuid(unsigned int leaf, unsigned int sub, unsigned int *out) {
    __cpuid_count(leaf, sub, out[0], out[1], out[2], out[3]);
}

/// Extended control register `xcr` (0: XCR0, the state the OS saves).
/// The CPU must have OSXSAVE (CPUID leaf 1, ecx bit 27), or it faults.
__attribute__((target("xsave"))) inline unsigned long long xgetbv(unsigned int xcr) {
    return _xgetbv(xcr);
}

/// The byte at I/O port `port`. Ring 0 (or an I/O privilege level that
/// allows it) only: user-mode code faults.
inline unsigned char port_in8(unsigned short port) {
    unsigned char v;
    __asm__ volatile("inb %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/// Writes `value` to I/O port `port`. Ring 0 only, as port_in8.
inline void port_out8(unsigned short port, unsigned char value) {
    __asm__ volatile("outb %0, %1" ::"a"(value), "Nd"(port));
}

/// The 16-bit word at I/O port `port`. Ring 0 only, as port_in8.
inline unsigned short port_in16(unsigned short port) {
    unsigned short v;
    __asm__ volatile("inw %1, %0" : "=a"(v) : "Nd"(port));
    return v;
}

/// Writes the word `value` to I/O port `port`. Ring 0 only, as port_in8.
inline void port_out16(unsigned short port, unsigned short value) {
    __asm__ volatile("outw %0, %1" ::"a"(value), "Nd"(port));
}

/// Reads `count` words from I/O port `port` into `to` with `rep insw`: an
/// ATA data register's sector moves as one string instruction, which is
/// the transfer the drive's PIO timing is specified for.
inline void port_in16_rep(unsigned short port, unsigned short *to, unsigned int count) {
    __asm__ volatile("cld\n\trep insw" : "+D"(to), "+c"(count) : "d"(port) : "memory");
}

/// Writes `count` words at `from` to I/O port `port` with `rep outsw`.
inline void port_out16_rep(unsigned short port, const unsigned short *from, unsigned int count) {
    __asm__ volatile("cld\n\trep outsw" : "+S"(from), "+c"(count) : "d"(port) : "memory");
}

/// Device memory at `addr`: a load or store the compiler keeps exactly as
/// written, never merged, split, reordered against another such access or
/// dropped. For memory-mapped I/O such as the VGA text buffer.
inline unsigned char mmio_read8(unsigned long long addr) {
    return *(volatile unsigned char *)(__UINTPTR_TYPE__)addr;
}

inline unsigned short mmio_read16(unsigned long long addr) {
    return *(volatile unsigned short *)(__UINTPTR_TYPE__)addr;
}

inline unsigned int mmio_read32(unsigned long long addr) {
    return *(volatile unsigned int *)(__UINTPTR_TYPE__)addr;
}

inline void mmio_write8(unsigned long long addr, unsigned char value) {
    *(volatile unsigned char *)(__UINTPTR_TYPE__)addr = value;
}

inline void mmio_write16(unsigned long long addr, unsigned short value) {
    *(volatile unsigned short *)(__UINTPTR_TYPE__)addr = value;
}

inline void mmio_write32(unsigned long long addr, unsigned int value) {
    *(volatile unsigned int *)(__UINTPTR_TYPE__)addr = value;
}

} // namespace x86
} // namespace arch
} // namespace os

#endif
