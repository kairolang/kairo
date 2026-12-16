/* --- The Kairo Project ------------------- Lib/os/include/float_env.h --- *
 *
 *   The floating-point environment every program starts in: round to
 *   nearest even, subnormals kept (no flush-to-zero, no denormals-are-zero),
 *   every exception masked, no flag raised. A hosted OS starts each process
 *   so; on a target with no OS the start code does it before any program
 *   code runs, because what the firmware or the reset leaves is not that
 *   (IA-32 UEFI hands over an x87 control word of 0x027F, 53-bit precision;
 *   aarch64's FPCR has no defined reset value). Threads copy their
 *   creator's (thread_rt.c), so only the first thread's is set here.
 *
 *       x86      MXCSR 0x1F80 where the build uses SSE, x87 control word
 *                0x037F
 *       aarch64  FPCR 0
 *       arm      FPSCR 0 (hard float)
 *       riscv    fcsr 0 (F or D in the build)
 *       loongarch64  FCSR0 0 (hard float)
 *
 *   Needs the float unit on: after os_vector_units_on (vector_units.h), and
 *   after OS_X86_SSE_ON in 32-bit x86 code.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#pragma once

__attribute__((always_inline)) static inline void os_float_env_default(void) {
#if defined(__i386__) || defined(__x86_64__)
    unsigned short cw = 0x037F;
    __asm__ volatile("fldcw %0" ::"m"(cw) : "memory");
#if defined(__SSE__)
    unsigned int csr = 0x1F80;
    __asm__ volatile("ldmxcsr %0" ::"m"(csr) : "memory");
#endif
#elif defined(__aarch64__) && defined(__ARM_FP)
    __asm__ volatile("msr fpcr, xzr" ::: "memory");
#elif defined(__arm__) && defined(__ARM_FP)
    unsigned int zero = 0;
    __asm__ volatile("vmsr fpscr, %0" ::"r"(zero) : "memory");
#elif defined(__riscv) && defined(__riscv_flen)
    __asm__ volatile("csrw fcsr, zero" ::: "memory");
#elif defined(__loongarch__) && defined(__loongarch_frlen) && __loongarch_frlen
    __asm__ volatile("movgr2fcsr $fcsr0, $zero" ::: "memory");
#endif
}
