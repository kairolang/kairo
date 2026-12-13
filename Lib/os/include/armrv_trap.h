/* --- The Kairo Project ------------------- Lib/os/include/armrv_trap.h --- *
 *
 *   The trap vectors of aarch64 and riscv64 with no OS, for the one file of
 *   the runtime that owns them in a link (virt_rt.c on QEMU's virt board,
 *   uefi_rt.c in a UEFI image, which installs them once boot services are
 *   gone):
 *
 *     faults     a synchronous exception (aarch64) or an exception (riscv64)
 *                runs os_trap_fault on a stack of its own (the faulting
 *                code's stack pointer may be the fault), which calls
 *                os_fault (nolibc_rt.c) with rt/crash.h's message and
 *                signal for the cause. The stack is one for all cores and
 *                taken with a lock: a second core that faults meanwhile
 *                waits for good, and the crash gate reports once anyway; a
 *                fault inside the handler waits for good too, a halt.
 *     interrupts every general and vector register, the return address and
 *                the status are saved on the interrupted stack (no red zone
 *                on either architecture), then os_trap_irq(cause, frame)
 *                runs; the scheduler (thread_rt.c) has the strong one and
 *                may switch threads inside it, the frame staying on the
 *                thread's stack. Without it an interrupt is a stray: the
 *                timers are masked and the interrupted code resumes with
 *                interrupts off.
 *
 *   os_trap_install points the calling core's VBAR_EL1, or stvec (and mtvec
 *   when running in machine mode, os_trap_mmode), at them. A UEFI image
 *   (OS_TRAP_FW) also has os_trap_install_fw for while boot services are
 *   up: faults in the image the runtime's, the firmware's own faults and
 *   every interrupt the firmware's (see below).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_ARMRV_TRAP_H
#define KAIRO_OS_ARMRV_TRAP_H

#include <stddef.h>
#include <stdint.h>

#include "armrv.h"
#include "rt/crash.h"

__attribute__((noreturn)) void os_fault(const unsigned char *msg, size_t len, int sig);

/* The fault handler's stack and its lock; the vectors load the stack's end. */
unsigned char     os_trap_fault_stack[8192] __attribute__((aligned(16)));
volatile uint32_t os_trap_fault_lock;

#if defined(OS_TRAP_FW)
/* A UEFI image before ExitBootServices (uefi_rt.c): the firmware keeps its
 * interrupts and its own faults. os_trap_install_fw keeps the firmware's
 * vector base and puts in vectors whose faults in the image are the
 * runtime's, while a fault elsewhere goes on to the firmware's entry
 * untouched, and whose interrupts go on to the firmware's entry and come back through os_trap_fw_back. While
 * os_trap_fw_wrap is set that saves the whole context and calls
 * os_trap_fw_tail(record), where the scheduler may switch threads
 * (thread_rt.c). The record, 32 bytes on the interrupted stack: x16 and x17
 * (t0 and t1), the interrupted pc, its status. os_trap_restore_fw puts the
 * firmware's base back before the image returns to it. */
uintptr_t         os_trap_fw_base;
volatile uint32_t os_trap_fw_wrap;
/* The image's range (LoadedImage, from uefi_rt.c), else empty: a fault
 * outside it is the firmware's own and goes to the firmware's handler,
 * which dumps it with every register as it was but x17 (t1), which holds
 * the jump. */
uintptr_t os_trap_img_lo, os_trap_img_size;
#if defined(__aarch64__)
uintptr_t os_trap_fw_tpidr; /* the firmware's TPIDR_EL1, read at install */
#endif

__attribute__((weak, used)) void os_trap_fw_tail(uintptr_t *rec) { (void)rec; }
#endif

#define OS_SAY_FAULT(m, sig)                                         \
    do {                                                             \
        static const char text[] = m;                                \
        os_fault((const unsigned char *)text, sizeof text - 1, sig); \
    } while (0)

#if defined(__aarch64__)

/* ESR_EL1's exception class: 0x00 an undefined instruction (udf), 0x3C a
 * brk (__builtin_trap), 0x20/0x21 an instruction abort, 0x24/0x25 a data
 * abort, 0x22 and 0x26 a misaligned PC or SP. */
__attribute__((noreturn, used)) void os_trap_fault(uint64_t esr) {
    uint64_t ec = (esr >> 26) & 0x3F;
    if (ec == 0x22 || ec == 0x26) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_BUS, KAIRO_RT_SIG_BUS);
    }
    if (ec == 0x20 || ec == 0x21 || ec == 0x24 || ec == 0x25) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_SEGV, KAIRO_RT_SIG_SEGV);
    }
    OS_SAY_FAULT(KAIRO_RT_SIG_MSG_ILL, KAIRO_RT_SIG_ILL);
}

__attribute__((weak, used)) void os_trap_irq(uintptr_t cause, void *frame) { os_trap_stray(cause, frame); }

/* The table: 16 entries of 128 bytes, 2 KiB aligned. An interrupt from the
 * running code (the current level, SP_ELx: 0x280 and 0x300) saves its frame
 * (800 bytes: x0-x30 at 0, ELR and SPSR at 248, FPSR and FPCR at 264,
 * q0-q31 at 288) and calls os_trap_irq; everything else is a fault. */
#define OS_TRAP_FAULT "  .balign 128\n" OS_TRAP_FAULT_BODY
#define OS_TRAP_FAULT_BODY                          \
    "  adrp x9, os_trap_fault_lock\n"                \
    "  add x9, x9, :lo12:os_trap_fault_lock\n"       \
    "1:\n  ldaxr w10, [x9]\n  cbnz w10, 1b\n"         \
    "  mov w10, #1\n  stxr w11, w10, [x9]\n  cbnz w11, 1b\n" \
    "  adrp x9, os_trap_fault_stack + 8192\n"        \
    "  add x9, x9, :lo12:os_trap_fault_stack + 8192\n" \
    "  mov sp, x9\n"                                 \
    "  mrs x0, esr_el1\n"                            \
    "  b os_trap_fault\n"
#define OS_TRAP_IRQ "  .balign 128\n  b os_trap_irq_entry\n"
/* x0-x30 into the frame at sp, then x0 and x1 are free */
#define OS_TRAP_XSAVE                                                                                          \
    "  stp x0, x1, [sp, #0]\n  stp x2, x3, [sp, #16]\n  stp x4, x5, [sp, #32]\n  stp x6, x7, [sp, #48]\n"         \
    "  stp x8, x9, [sp, #64]\n  stp x10, x11, [sp, #80]\n  stp x12, x13, [sp, #96]\n  stp x14, x15, [sp, #112]\n"   \
    "  stp x16, x17, [sp, #128]\n  stp x18, x19, [sp, #144]\n  stp x20, x21, [sp, #160]\n  stp x22, x23, [sp, #176]\n" \
    "  stp x24, x25, [sp, #192]\n  stp x26, x27, [sp, #208]\n  stp x28, x29, [sp, #224]\n  str x30, [sp, #240]\n"
#define OS_TRAP_XLOAD                                                                                          \
    "  ldp x2, x3, [sp, #16]\n  ldp x4, x5, [sp, #32]\n  ldp x6, x7, [sp, #48]\n"                                  \
    "  ldp x8, x9, [sp, #64]\n  ldp x10, x11, [sp, #80]\n  ldp x12, x13, [sp, #96]\n  ldp x14, x15, [sp, #112]\n"   \
    "  ldp x16, x17, [sp, #128]\n  ldp x18, x19, [sp, #144]\n  ldp x20, x21, [sp, #160]\n  ldp x22, x23, [sp, #176]\n" \
    "  ldp x24, x25, [sp, #192]\n  ldp x26, x27, [sp, #208]\n  ldp x28, x29, [sp, #224]\n  ldr x30, [sp, #240]\n"   \
    "  ldp x0, x1, [sp, #0]\n"
/* FPSR, FPCR and q0-q31; uses x0 and x1 */
#define OS_TRAP_VSAVE                                                                                          \
    "  mrs x0, fpsr\n  mrs x1, fpcr\n  stp x0, x1, [sp, #264]\n"                                                  \
    "  add x0, sp, #288\n"                                                                                     \
    "  stp q0, q1, [x0, #0]\n  stp q2, q3, [x0, #32]\n  stp q4, q5, [x0, #64]\n  stp q6, q7, [x0, #96]\n"         \
    "  stp q8, q9, [x0, #128]\n  stp q10, q11, [x0, #160]\n  stp q12, q13, [x0, #192]\n  stp q14, q15, [x0, #224]\n" \
    "  stp q16, q17, [x0, #256]\n  stp q18, q19, [x0, #288]\n  stp q20, q21, [x0, #320]\n  stp q22, q23, [x0, #352]\n" \
    "  stp q24, q25, [x0, #384]\n  stp q26, q27, [x0, #416]\n  stp q28, q29, [x0, #448]\n  stp q30, q31, [x0, #480]\n"
#define OS_TRAP_VLOAD                                                                                          \
    "  add x0, sp, #288\n"                                                                                     \
    "  ldp q0, q1, [x0, #0]\n  ldp q2, q3, [x0, #32]\n  ldp q4, q5, [x0, #64]\n  ldp q6, q7, [x0, #96]\n"         \
    "  ldp q8, q9, [x0, #128]\n  ldp q10, q11, [x0, #160]\n  ldp q12, q13, [x0, #192]\n  ldp q14, q15, [x0, #224]\n" \
    "  ldp q16, q17, [x0, #256]\n  ldp q18, q19, [x0, #288]\n  ldp q20, q21, [x0, #320]\n  ldp q22, q23, [x0, #352]\n" \
    "  ldp q24, q25, [x0, #384]\n  ldp q26, q27, [x0, #416]\n  ldp q28, q29, [x0, #448]\n  ldp q30, q31, [x0, #480]\n" \
    "  ldp x0, x1, [sp, #264]\n  msr fpsr, x0\n  msr fpcr, x1\n"
__asm__(".text\n"
        ".balign 2048\n"
        "os_trap_vectors:\n"
        OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT
        OS_TRAP_FAULT OS_TRAP_IRQ OS_TRAP_IRQ OS_TRAP_FAULT
        OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT
        OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT
        "os_trap_irq_entry:\n"
        "  sub sp, sp, #800\n"
        OS_TRAP_XSAVE
        "  mrs x0, elr_el1\n  mrs x1, spsr_el1\n  stp x0, x1, [sp, #248]\n"
        OS_TRAP_VSAVE
        "  mov x0, #0\n  mov x1, sp\n  bl os_trap_irq\n"
        OS_TRAP_VLOAD
        "  ldp x0, x1, [sp, #248]\n  msr elr_el1, x0\n  msr spsr_el1, x1\n"
        OS_TRAP_XLOAD
        "  add sp, sp, #800\n"
        "  eret\n");

#if defined(OS_TRAP_FW)
/* Before ExitBootServices: an interrupt goes on to the firmware's entry at
 * the same offset (os_trap_fw_base), with x16, x17, ELR and SPSR kept in 32
 * bytes on the interrupted stack, ELR aimed at os_trap_fw_back and SPSR's I
 * set: the firmware's eret lands there with IRQs masked and every register
 * but x16 and x17 as interrupted. x16 holds the jump. A synchronous
 * exception or SError is ours when its ELR is in the image, else the
 * firmware's own and it goes on to the firmware's entry (OS_TRAP_FWFAULT),
 * which dumps it. The image runs at EL1h (SP_ELx); EDK2's handlers run on
 * SP_EL0 (EL1t), so SP_EL0 is never scratch here. A trap from EL1t
 * (0x000 to 0x180) is the firmware's inside its own handler: it goes on
 * untouched, with no record, since an eret to EL1t would land on SP_EL0,
 * not the stack the record is on. */
#define OS_TRAP_FWD(off)                                                                \
    "  .balign 128\n  sub sp, sp, #32\n  stp x16, x17, [sp]\n"                          \
    "  mrs x16, elr_el1\n  mrs x17, spsr_el1\n  stp x16, x17, [sp, #16]\n"              \
    "  adr x16, os_trap_fw_back\n  msr elr_el1, x16\n"                                  \
    "  orr x17, x17, #0x80\n  msr spsr_el1, x17\n"                                      \
    "  adrp x16, os_trap_fw_base\n  ldr x16, [x16, :lo12:os_trap_fw_base]\n"            \
    "  add x16, x16, #" #off "\n  br x16\n"
/* x16 waits in TPIDR_EL1 while ELR is tested, then TPIDR_EL1 gets the
 * firmware's value back (os_trap_fw_tpidr) before either path: the firmware
 * sees every register as it was but x17. */
#define OS_TRAP_FWFAULT(off)                                                               \
    "  .balign 128\n  msr tpidr_el1, x16\n  mrs x17, elr_el1\n"                             \
    "  adrp x16, os_trap_img_lo\n  ldr x16, [x16, :lo12:os_trap_img_lo]\n  sub x17, x17, x16\n" \
    "  adrp x16, os_trap_img_size\n  ldr x16, [x16, :lo12:os_trap_img_size]\n  cmp x17, x16\n" \
    "  mrs x16, tpidr_el1\n"                                                               \
    "  adrp x17, os_trap_fw_tpidr\n  ldr x17, [x17, :lo12:os_trap_fw_tpidr]\n  msr tpidr_el1, x17\n" \
    "  b.lo os_trap_fw_ours\n" OS_TRAP_FWJMP(off)
/* straight on to the firmware's entry, x17 holding the jump */
#define OS_TRAP_FWJMP(off) \
    "  adrp x17, os_trap_fw_base\n  ldr x17, [x17, :lo12:os_trap_fw_base]\n  add x17, x17, #" #off "\n  br x17\n"
#define OS_TRAP_FWGO(off) "  .balign 128\n" OS_TRAP_FWJMP(off)
__asm__(".text\n"
        ".balign 2048\n"
        "os_trap_vectors_fw:\n"
        OS_TRAP_FWGO(0x000) OS_TRAP_FWGO(0x080) OS_TRAP_FWGO(0x100) OS_TRAP_FWGO(0x180)
        OS_TRAP_FWFAULT(0x200) OS_TRAP_FWD(0x280) OS_TRAP_FWD(0x300) OS_TRAP_FWFAULT(0x380)
        OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT
        OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT OS_TRAP_FAULT
        "os_trap_fw_ours:\n"
        OS_TRAP_FAULT_BODY
        "os_trap_fw_back:\n"
        "  adrp x16, os_trap_fw_wrap\n  ldr w16, [x16, :lo12:os_trap_fw_wrap]\n  cbz w16, 1f\n"
        "  sub sp, sp, #800\n"
        OS_TRAP_XSAVE
        OS_TRAP_VSAVE
        "  add x0, sp, #800\n  bl os_trap_fw_tail\n"
        OS_TRAP_VLOAD
        OS_TRAP_XLOAD
        "  add sp, sp, #800\n"
        "1:\n  ldp x16, x17, [sp, #16]\n  msr elr_el1, x16\n  msr spsr_el1, x17\n"
        "  ldp x16, x17, [sp]\n  add sp, sp, #32\n  eret\n");
extern char os_trap_vectors_fw[];
#endif

extern char os_trap_vectors[];

int os_trap_mmode; /* never on aarch64 */

void os_trap_install(void) { __asm__ volatile("msr vbar_el1, %0\n isb" ::"r"(os_trap_vectors) : "memory"); }

#if defined(OS_TRAP_FW)
void os_trap_install_fw(void) {
    __asm__ volatile("mrs %0, vbar_el1" : "=r"(os_trap_fw_base));
    __asm__ volatile("mrs %0, tpidr_el1" : "=r"(os_trap_fw_tpidr));
    __asm__ volatile("msr vbar_el1, %0\n isb" ::"r"(os_trap_vectors_fw) : "memory");
}

void os_trap_restore_fw(void) {
    if (os_trap_fw_base) {
        __asm__ volatile("msr vbar_el1, %0\n isb" ::"r"(os_trap_fw_base) : "memory");
    }
}
#endif

#elif defined(__riscv)

/* mcause / scause, interrupts aside: 2 an illegal instruction (unimp, which
 * __builtin_trap is), 3 a breakpoint, 0/4/6 a misaligned access, 1/5/7 an
 * access fault, 12/13/15 a page fault. */
__attribute__((noreturn, used)) void os_trap_fault(uint64_t cause) {
    if (cause == 0 || cause == 4 || cause == 6) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_BUS, KAIRO_RT_SIG_BUS);
    }
    if (cause == 2 || cause == 3) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_ILL, KAIRO_RT_SIG_ILL);
    }
    OS_SAY_FAULT(KAIRO_RT_SIG_MSG_SEGV, KAIRO_RT_SIG_SEGV);
}

__attribute__((weak, used)) void os_trap_irq(uintptr_t cause, void *frame) { os_trap_stray(cause, frame); }

#if defined(__riscv_flen) && __riscv_flen >= 64
#define OS_TRAP_FSAVE                                                                                                  \
    "  fsd f0, 272(sp)\n  fsd f1, 280(sp)\n  fsd f2, 288(sp)\n  fsd f3, 296(sp)\n  fsd f4, 304(sp)\n  fsd f5, 312(sp)\n"     \
    "  fsd f6, 320(sp)\n  fsd f7, 328(sp)\n  fsd f8, 336(sp)\n  fsd f9, 344(sp)\n  fsd f10, 352(sp)\n  fsd f11, 360(sp)\n"   \
    "  fsd f12, 368(sp)\n  fsd f13, 376(sp)\n  fsd f14, 384(sp)\n  fsd f15, 392(sp)\n  fsd f16, 400(sp)\n  fsd f17, 408(sp)\n" \
    "  fsd f18, 416(sp)\n  fsd f19, 424(sp)\n  fsd f20, 432(sp)\n  fsd f21, 440(sp)\n  fsd f22, 448(sp)\n  fsd f23, 456(sp)\n" \
    "  fsd f24, 464(sp)\n  fsd f25, 472(sp)\n  fsd f26, 480(sp)\n  fsd f27, 488(sp)\n  fsd f28, 496(sp)\n  fsd f29, 504(sp)\n" \
    "  fsd f30, 512(sp)\n  fsd f31, 520(sp)\n  frcsr t0\n  sd t0, 528(sp)\n"
#define OS_TRAP_FLOAD                                                                                                  \
    "  ld t0, 528(sp)\n  fscsr t0\n"                                                                                    \
    "  fld f0, 272(sp)\n  fld f1, 280(sp)\n  fld f2, 288(sp)\n  fld f3, 296(sp)\n  fld f4, 304(sp)\n  fld f5, 312(sp)\n"     \
    "  fld f6, 320(sp)\n  fld f7, 328(sp)\n  fld f8, 336(sp)\n  fld f9, 344(sp)\n  fld f10, 352(sp)\n  fld f11, 360(sp)\n"   \
    "  fld f12, 368(sp)\n  fld f13, 376(sp)\n  fld f14, 384(sp)\n  fld f15, 392(sp)\n  fld f16, 400(sp)\n  fld f17, 408(sp)\n" \
    "  fld f18, 416(sp)\n  fld f19, 424(sp)\n  fld f20, 432(sp)\n  fld f21, 440(sp)\n  fld f22, 448(sp)\n  fld f23, 456(sp)\n" \
    "  fld f24, 464(sp)\n  fld f25, 472(sp)\n  fld f26, 480(sp)\n  fld f27, 488(sp)\n  fld f28, 496(sp)\n  fld f29, 504(sp)\n" \
    "  fld f30, 512(sp)\n  fld f31, 520(sp)\n"
#else
#define OS_TRAP_FSAVE ""
#define OS_TRAP_FLOAD ""
#endif

/* The fault entry of either mode: the lock, then the stack. lla, not la:
 * in a position-independent image (UEFI) la goes through the GOT. */
#define OS_TRAP_FAULT_ENTRY(csr)                                         \
    "  lla t0, os_trap_fault_lock\n  li t1, 1\n"                          \
    "1:\n  amoswap.w.aq t2, t1, (t0)\n  bnez t2, 1b\n"                    \
    "  lla sp, os_trap_fault_stack + 8192\n  csrr a0, " csr "\n  j os_trap_fault\n"

/* x1 and x3-x31 into the frame at sp, at 8 * the register's number */
#define OS_TRAP_XSAVE                                                                                          \
    "  sd x1, 8(sp)\n  sd x3, 24(sp)\n  sd x4, 32(sp)\n  sd x5, 40(sp)\n  sd x6, 48(sp)\n  sd x7, 56(sp)\n"          \
    "  sd x8, 64(sp)\n  sd x9, 72(sp)\n  sd x10, 80(sp)\n  sd x11, 88(sp)\n  sd x12, 96(sp)\n  sd x13, 104(sp)\n"    \
    "  sd x14, 112(sp)\n  sd x15, 120(sp)\n  sd x16, 128(sp)\n  sd x17, 136(sp)\n  sd x18, 144(sp)\n  sd x19, 152(sp)\n" \
    "  sd x20, 160(sp)\n  sd x21, 168(sp)\n  sd x22, 176(sp)\n  sd x23, 184(sp)\n  sd x24, 192(sp)\n  sd x25, 200(sp)\n" \
    "  sd x26, 208(sp)\n  sd x27, 216(sp)\n  sd x28, 224(sp)\n  sd x29, 232(sp)\n  sd x30, 240(sp)\n  sd x31, 248(sp)\n"
#define OS_TRAP_XLOAD                                                                                          \
    "  ld x1, 8(sp)\n  ld x3, 24(sp)\n  ld x4, 32(sp)\n  ld x5, 40(sp)\n  ld x6, 48(sp)\n  ld x7, 56(sp)\n"          \
    "  ld x8, 64(sp)\n  ld x9, 72(sp)\n  ld x10, 80(sp)\n  ld x11, 88(sp)\n  ld x12, 96(sp)\n  ld x13, 104(sp)\n"    \
    "  ld x14, 112(sp)\n  ld x15, 120(sp)\n  ld x16, 128(sp)\n  ld x17, 136(sp)\n  ld x18, 144(sp)\n  ld x19, 152(sp)\n" \
    "  ld x20, 160(sp)\n  ld x21, 168(sp)\n  ld x22, 176(sp)\n  ld x23, 184(sp)\n  ld x24, 192(sp)\n  ld x25, 200(sp)\n" \
    "  ld x26, 208(sp)\n  ld x27, 216(sp)\n  ld x28, 224(sp)\n  ld x29, 232(sp)\n  ld x30, 240(sp)\n  ld x31, 248(sp)\n"

/* Supervisor mode: one entry (direct mode). An exception is a fault; an
 * interrupt saves its frame (544 bytes: x1-x31 at 8 * the register's
 * number, sepc at 256, sstatus at 264, f0-f31 at 272, fcsr at 528) and
 * calls os_trap_irq. sscratch holds t0 for the first two instructions: the
 * image owns it once boot services are gone. Machine mode takes faults
 * only. */
__asm__(".text\n"
        ".balign 4\n"
        "os_trap_s:\n"
        "  csrw sscratch, t0\n"
        "  csrr t0, scause\n"
        "  bltz t0, 2f\n"
        OS_TRAP_FAULT_ENTRY("scause")
        "2:\n"
        "  csrr t0, sscratch\n"
        "  addi sp, sp, -544\n"
        OS_TRAP_XSAVE
        "  csrr t0, sepc\n  sd t0, 256(sp)\n  csrr t0, sstatus\n  sd t0, 264(sp)\n"
        OS_TRAP_FSAVE
        "  csrr a0, scause\n  mv a1, sp\n  call os_trap_irq\n"
        OS_TRAP_FLOAD
        "  ld t0, 256(sp)\n  csrw sepc, t0\n  ld t0, 264(sp)\n  csrw sstatus, t0\n"
        OS_TRAP_XLOAD
        "  addi sp, sp, 544\n"
        "  sret\n"
        ".balign 4\n"
        "os_trap_m:\n"
        OS_TRAP_FAULT_ENTRY("mcause"));

#if defined(OS_TRAP_FW)
/* Before ExitBootServices sscratch is EDK2's (its firmware context), set
 * once before the image starts: this entry parks t0 there only until the
 * cause is known, and puts EDK2's value (os_trap_fw_sscratch) back before
 * anything else runs. An interrupt (the stack is good) keeps t0 and t1 on
 * the interrupted stack (the record) and goes on to the firmware's entry
 * (os_trap_fw_base), with sepc aimed at os_trap_fw_back and SPIE clear: the
 * firmware's sret lands there in supervisor mode, interrupts off, every
 * register but t0 as interrupted. t0 holds the jump. An exception touches
 * no stack: ours when sepc is in the image, else on to the firmware's
 * entry with every register as it was but t1. */
__asm__(".text\n"
        ".balign 4\n"
        "os_trap_s_fw:\n"
        "  csrw sscratch, t0\n"
        "  csrr t0, scause\n  bgez t0, 3f\n"
        "  addi sp, sp, -32\n  sd t1, 8(sp)\n  csrr t1, sscratch\n  sd t1, 0(sp)\n"
        "  lla t0, os_trap_fw_sscratch\n  ld t0, 0(t0)\n  csrw sscratch, t0\n"
        "  csrr t0, sepc\n  sd t0, 16(sp)\n  csrr t0, sstatus\n  sd t0, 24(sp)\n"
        "  lla t0, os_trap_fw_back\n  csrw sepc, t0\n  li t0, 0x20\n  csrc sstatus, t0\n"
        "  lla t0, os_trap_fw_base\n  ld t0, 0(t0)\n  ld t1, 8(sp)\n  jr t0\n"
        "3:\n"
        "  csrr t1, sepc\n"
        "  lla t0, os_trap_img_lo\n  ld t0, 0(t0)\n  sub t1, t1, t0\n"
        "  lla t0, os_trap_img_size\n  ld t0, 0(t0)\n  bltu t1, t0, 4f\n"
        "  lla t1, os_trap_fw_sscratch\n  ld t1, 0(t1)\n  csrrw t0, sscratch, t1\n"
        "  lla t1, os_trap_fw_base\n  ld t1, 0(t1)\n  jr t1\n"
        "4:\n"
        "  lla t0, os_trap_fw_sscratch\n  ld t0, 0(t0)\n  csrw sscratch, t0\n"
        OS_TRAP_FAULT_ENTRY("scause")
        "os_trap_fw_back:\n"
        "  lla t0, os_trap_fw_wrap\n  lw t0, 0(t0)\n  beqz t0, 1f\n"
        "  addi sp, sp, -544\n"
        OS_TRAP_XSAVE
        OS_TRAP_FSAVE
        "  addi a0, sp, 544\n  call os_trap_fw_tail\n"
        OS_TRAP_FLOAD
        OS_TRAP_XLOAD
        "  addi sp, sp, 544\n"
        "1:\n  ld t0, 16(sp)\n  csrw sepc, t0\n  ld t0, 24(sp)\n  csrw sstatus, t0\n"
        "  ld t0, 0(sp)\n  ld t1, 8(sp)\n  addi sp, sp, 32\n  sret\n");
extern char os_trap_s_fw[];
uintptr_t   os_trap_fw_sscratch; /* EDK2's sscratch, read at install */
#endif

extern char os_trap_s[];
extern char os_trap_m[];

int os_trap_mmode; /* the program runs in machine mode: no SBI below it */

/* stvec is writable from M-mode and S-mode alike. mtvec only from M-mode:
 * under an SBI firmware (S-mode) the write traps, and stvec, already set to
 * the instruction after it, takes that trap and goes on, which also tells
 * the two apart. The trap leaves supervisor interrupts off. */
void os_trap_install(void) {
    int m;
    __asm__ volatile("  li %0, 0\n"
                     "  lla t0, 1f\n"
                     "  csrw stvec, t0\n"
                     "  csrw mtvec, %1\n"
                     "  li %0, 1\n"
                     "  .balign 4\n"
                     "1:\n"
                     "  csrw stvec, %2\n"
                     : "=&r"(m)
                     : "r"(os_trap_m), "r"(os_trap_s)
                     : "t0", "memory");
    os_trap_mmode = m;
}

#if defined(OS_TRAP_FW)
/* UEFI runs in supervisor mode. A vectored stvec (mode 1) is left alone:
 * the firmware's interrupts stay its own and faults its dump. */
void os_trap_install_fw(void) {
    uintptr_t v;
    __asm__ volatile("csrr %0, stvec" : "=r"(v));
    if (v & 3) {
        return;
    }
    os_trap_fw_base = v;
    __asm__ volatile("csrr %0, sscratch" : "=r"(os_trap_fw_sscratch));
    __asm__ volatile("csrw stvec, %0" ::"r"(os_trap_s_fw) : "memory");
}

void os_trap_restore_fw(void) {
    if (os_trap_fw_base) {
        __asm__ volatile("csrw stvec, %0" ::"r"(os_trap_fw_base) : "memory");
    }
}
#endif

#endif

#endif
