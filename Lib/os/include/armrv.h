/* --- The Kairo Project ------------------------ Lib/os/include/armrv.h --- *
 *
 *   The firmware calls of aarch64 and riscv64 with no OS, shared by the
 *   runtime's files (header-only, every function static):
 *
 *     os_sbi    a call into the SBI firmware below supervisor mode (OpenSBI
 *               on QEMU's virt board, under UEFI too): extension in a7,
 *               function in a6, arguments in a0 to a2; the error comes back
 *               in a0 and the value in a1 (SBI specification, binary
 *               encoding).
 *     os_trap_stray  what an interrupt nothing owns gets (armrv_trap.h).
 *     os_psci   a PSCI call: the function id in x0, arguments in x1 to x3,
 *               the result in x0, through hvc or smc (the conduit the
 *               firmware's tables name; Arm DEN0022).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_ARMRV_H
#define KAIRO_OS_ARMRV_H

#include <stdint.h>

#if defined(__riscv)

#define OS_SBI_BASE 0x10
#define OS_SBI_TIME 0x54494D45
#define OS_SBI_IPI  0x735049
#define OS_SBI_HSM  0x48534D
#define OS_SBI_DBCN 0x4442434E

struct os_sbiret {
    long err, val;
};

__attribute__((unused)) static struct os_sbiret os_sbi(long ext, long fid, long a0, long a1, long a2) {
    register long r0 __asm__("a0") = a0;
    register long r1 __asm__("a1") = a1;
    register long r2 __asm__("a2") = a2;
    register long r6 __asm__("a6") = fid;
    register long r7 __asm__("a7") = ext;
    __asm__ volatile("ecall" : "+r"(r0), "+r"(r1) : "r"(r2), "r"(r6), "r"(r7) : "memory");
    struct os_sbiret r = {r0, r1};
    return r;
}

/* Whether the firmware has extension `ext` (sbi_probe_extension). */
__attribute__((unused)) static int os_sbi_has(long ext) { return os_sbi(OS_SBI_BASE, 3, ext, 0, 0).val != 0; }

/* An interrupt nothing owns: its source is disabled (the sie bit of its
 * cause). */
__attribute__((unused)) static void os_trap_stray(uintptr_t cause, void *frame) {
    (void)frame;
    __asm__ volatile("csrc sie, %0" ::"r"((uintptr_t)1 << (cause & 63)));
}

#endif

#if defined(__aarch64__)

/* An interrupt nothing owns: both timers masked, and the interrupted code
 * resumes with interrupts off (the I bit of the SPSR armrv_trap.h saved at
 * 256 in the frame). */
__attribute__((unused)) static void os_trap_stray(uintptr_t cause, void *frame) {
    (void)cause;
    __asm__ volatile("msr cntv_ctl_el0, %0\n  msr cntp_ctl_el0, %0" ::"r"((uint64_t)2));
    *(uint64_t *)((unsigned char *)frame + 256) |= 0x80;
}

__attribute__((unused)) static int64_t os_psci(int hvc, uint64_t fn, uint64_t a1, uint64_t a2, uint64_t a3) {
    register uint64_t x0 __asm__("x0") = fn;
    register uint64_t x1 __asm__("x1") = a1;
    register uint64_t x2 __asm__("x2") = a2;
    register uint64_t x3 __asm__("x3") = a3;
    if (hvc) {
        __asm__ volatile("hvc #0" : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3)::"memory");
    } else {
        __asm__ volatile("smc #0" : "+r"(x0), "+r"(x1), "+r"(x2), "+r"(x3)::"memory");
    }
    return (int64_t)x0;
}

#endif

#endif
