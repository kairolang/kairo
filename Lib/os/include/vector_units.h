/* --- The Kairo Project ----------------- Lib/os/include/vector_units.h --- *
 *
 *   The vector units on, for an image the firmware starts with them off:
 *   the first code of every UEFI entry the os layer has (uefi_start.c, the
 *   --freestanding entry) calls os_vector_units_on() before any other code
 *   of the image, which the compiler may vectorize. Nothing to do on a
 *   target whose firmware leaves them on.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

/* 32-bit x86 with no OS (BIOS, --freestanding): SSE on (CR0.EM clear,
 * CR0.MP, CR4.OSFXSR and OSXMMEXCPT set). The prelude's f16 and bf16 have
 * the program built with SSE2, and an SSE instruction faults until this
 * ran, so it is assembly for an entry stub to run before any compiled
 * code; the same text serves 16-bit code, where the assembler adds the
 * operand-size prefixes. Clobbers EAX. */
#define OS_X86_SSE_ON              \
    "  movl %cr0, %eax\n"          \
    "  andl $-5, %eax\n" /* EM off */ \
    "  orl $2, %eax\n"   /* MP on */  \
    "  movl %eax, %cr0\n"          \
    "  movl %cr4, %eax\n"          \
    "  orl $0x600, %eax\n" /* OSFXSR, OSXMMEXCPT */ \
    "  movl %eax, %cr4\n"

/* loongarch64: EDK2 hands over EUEN with FPEN alone, and a build for
 * la64v1.0 uses LSX: its first vector instruction would raise SXD. SXE on,
 * and ASXE in a build with LASX, where CPUCFG word 2 says the unit is there
 * (bits 6, 7). Always inlined: it runs before anything else may. */
__attribute__((always_inline)) static inline void os_vector_units_on(void) {
#if defined(__loongarch__)
    unsigned int c2;
    __asm__ volatile("cpucfg %0, %1" : "=r"(c2) : "r"(2));
    unsigned long on = 0;
#if defined(__loongarch_sx)
    on |= (c2 >> 6 & 1) << 1;
#endif
#if defined(__loongarch_asx)
    on |= (c2 >> 7 & 1) << 2;
#endif
    register unsigned long m __asm__("$t0") = 6; /* EUEN.SXE, ASXE */
    __asm__ volatile("csrxchg %0, %1, 0x2" : "+r"(on) : "r"(m) : "memory");
#endif
}
