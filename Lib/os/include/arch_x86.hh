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

} // namespace x86
} // namespace arch
} // namespace os

#endif
