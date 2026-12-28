/* --- The Kairo Project -------------------- Lib/os/include/legacy_rt.c --- *
 *
 *   The machine half of the runtime of an x86 program with no OS (BIOS;
 *   nolibc_rt.c has the rest): the crash family. The message goes to the
 *   first serial port and to port 0xE9 (x86_rt.c), which work in real and in
 *   protected mode where the BIOS's int 10h works in real mode only; then
 *   interrupts are masked and the CPU halts for good.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>

#include "rt/crash.h"

void os_x86_say(const unsigned char *msg, size_t len);

/* The runtime's console. */
void os_rt_say(const unsigned char *msg, size_t len) { os_x86_say(msg, len); }

void kairo_rt_crash_enter(void);

/* The report: the message and a newline, then the end. Entered only after
 * kairo_rt_crash_enter (nolibc_rt.c) gave this thread the crash. */
__attribute__((noreturn)) static void os_crash_report(const unsigned char *msg, size_t len) {
    if (!msg) {
        len = 0;
    }
    if (len > KAIRO_RT_CRASH_MAX) {
        len = KAIRO_RT_CRASH_MAX;
    }
    os_x86_say(msg, len);
    os_x86_say((const unsigned char *)"\n", 1);
    for (;;) {
        __asm__ volatile("cli; hlt");
    }
}

__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) {
    kairo_rt_crash_enter();
    os_crash_report(msg, len);
}

__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) {
    kairo_rt_crash_enter();
    (void)code;
    os_crash_report(msg, len);
}

__attribute__((noreturn)) void kairo_rt_signal(const unsigned char *msg, size_t len, int sig) {
    kairo_rt_crash_enter();
    (void)sig;
    os_crash_report(msg, len);
}

#if defined(__i386__) && !defined(__kairo_env_code16__)
/* --- BIOS calls from 32-bit code ---------------------------------------------
 *
 *   legacy.hh's bios_int in 32-bit code: protected mode is left for real
 *   mode for one `int` and entered again, as a boot loader's thunk does.
 *   The real-mode half (os_rm_blob) runs below 1 MiB, copied to OS_RM_AT at
 *   the first call, with its stack under OS_RM_SP; legacy.hh's bounce slots
 *   follow, up to the boot sector's 0x7C00. That range, above the BIOS data
 *   area and under the boot sector, is what a BIOS boot leaves free, and
 *   none of the runtime's own: the heap of 32-bit code lies above the
 *   image, the other cores' trampoline page is 0x8000 or, for an image below
 *   1 MiB, the page after it.
 *
 *   A call: the flags kept and interrupts off, NMI masked (CMOS index port)
 *   while the descriptor tables do not fit the mode; the program's GDT,
 *   IDT, CR0, segment registers and stack pointer saved; the thunk's own
 *   GDT (0x08 flat 32-bit code, 0x10 flat data, 0x18 and 0x20 the 64 KiB
 *   16-bit code and data whose limits real mode keeps); 16-bit protected
 *   mode; CR0.PE and PG off; real mode with CS = DS = ES = SS = 0 but ES
 *   from the registers, the IVT at 0, NMI open and interrupts on for the
 *   `int` (a BIOS waits on its own interrupts). Back the same way: the
 *   thunk's GDT, CR0 as it was (with paging, the first MiB and the image
 *   must be mapped one to one), the program's tables, segments, stack and
 *   flags. The 8259s and the local APIC are as the BIOS needs them: the
 *   BIOS's own with no scheduler, else thread_rt.c's os_bios_irqs gives
 *   them back for the call. A20 is left as it is.
 *
 *   Whether there is a BIOS: legacy_start.cc's os_bios_booted, set when the
 *   loader named a BIOS boot drive and no EFI system table. With no start
 *   code (--entry, --freestanding) the program called the BIOS knowing it
 *   is there. An image that covers the low memory has no BIOS calls. */

#include <stdint.h>
#include <string.h>

#define OS_RM_AT  0x600  /* the real-mode half, at most 512 bytes */
#define OS_RM_SP  0x1800 /* its stack's top, 4 KiB down to 0x800 */
#define OS_RM_TOP 0x7C00 /* the end of the low memory BIOS calls use */
#define OS_RM_S2(x) #x
#define OS_RM_S(x)  OS_RM_S2(x)
#define OS_RM(sym)  OS_RM_S(OS_RM_AT) "+(" #sym "-os_rm_blob)"

__asm__(".section .text.os_rm,\"ax\",@progbits\n"
        ".p2align 4\n"
        ".globl os_rm_blob, os_rm_blob_end, os_rm_regs, os_rm_int\n"
        "os_rm_blob:\n"
        ".code16\n"
        /* 16-bit protected mode at OS_RM_AT, CS = 0x18 */
        "  movw $0x20, %ax\n"
        "  movw %ax, %ds\n  movw %ax, %es\n  movw %ax, %fs\n  movw %ax, %gs\n  movw %ax, %ss\n"
        "  movl %cr0, %eax\n"
        "  andl $0x7FFFFFFE, %eax\n"
        "  movl %eax, %cr0\n"
        "  ljmpw $0, $" OS_RM(1f) "\n"
        "1:\n"
        /* real mode */
        "  xorw %ax, %ax\n"
        "  movw %ax, %ds\n  movw %ax, %fs\n  movw %ax, %gs\n  movw %ax, %ss\n"
        "  movl $" OS_RM_S(OS_RM_SP) ", %esp\n"
        "  lidtl " OS_RM(os_rm_ivt) "\n"
        "  movb $0x0D, %al\n  outb %al, $0x70\n"
        "  movw " OS_RM(os_rm_regs) "+26, %es\n"
        "  movl " OS_RM(os_rm_regs) "+4, %ebx\n"
        "  movl " OS_RM(os_rm_regs) "+8, %ecx\n"
        "  movl " OS_RM(os_rm_regs) "+12, %edx\n"
        "  movl " OS_RM(os_rm_regs) "+16, %esi\n"
        "  movl " OS_RM(os_rm_regs) "+20, %edi\n"
        "  movl " OS_RM(os_rm_regs) ", %eax\n"
        "  sti\n"
        "os_rm_int:\n"
        "  int $0\n"
        "  cli\n"
        /* through CS, which the BIOS cannot have changed: DS may be */
        "  setc %cs:" OS_RM(os_rm_regs) "+24\n"
        "  setz %cs:" OS_RM(os_rm_regs) "+25\n"
        "  movl %eax, %cs:" OS_RM(os_rm_regs) "\n"
        "  movl %ebx, %cs:" OS_RM(os_rm_regs) "+4\n"
        "  movl %ecx, %cs:" OS_RM(os_rm_regs) "+8\n"
        "  movl %edx, %cs:" OS_RM(os_rm_regs) "+12\n"
        "  movl %esi, %cs:" OS_RM(os_rm_regs) "+16\n"
        "  movl %edi, %cs:" OS_RM(os_rm_regs) "+20\n"
        "  movb $0x8D, %al\n  outb %al, $0x70\n"
        "  lgdtl %cs:" OS_RM(os_rm_gdtr) "\n"
        "  movl %cr0, %eax\n"
        "  orb $1, %al\n"
        "  movl %eax, %cr0\n"
        "  ljmpl $0x08, $os_rm_back\n"
        ".code32\n"
        ".p2align 3\n"
        "os_rm_gdt:\n"
        "  .quad 0\n"
        "  .quad 0x00CF9A000000FFFF\n"
        "  .quad 0x00CF92000000FFFF\n"
        "  .quad 0x00009A000000FFFF\n"
        "  .quad 0x000092000000FFFF\n"
        "os_rm_gdtr:\n"
        "  .word 39\n  .long " OS_RM(os_rm_gdt) "\n"
        "os_rm_ivt:\n"
        "  .word 0x3FF\n  .long 0\n"
        "os_rm_regs:\n"
        "  .fill 28, 1, 0\n"
        "os_rm_blob_end:\n"
        /* the program's state across a call */
        ".section .bss.os_rm,\"aw\",@nobits\n"
        ".p2align 2\n"
        "os_rm_pm_gdtr: .zero 8\n"
        "os_rm_pm_idtr: .zero 8\n"
        "os_rm_pm_cr0: .zero 4\n"
        "os_rm_pm_esp: .zero 4\n"
        "os_rm_pm_sel: .zero 12\n" /* CS, DS, ES, FS, GS, SS */
        ".text\n"
        ".p2align 4\n"
        ".globl os_rm_switch\n"
        "os_rm_switch:\n"
        "  pushl %ebp\n  pushl %ebx\n  pushl %esi\n  pushl %edi\n"
        "  pushfl\n"
        "  cli\n"
        "  movb $0x8D, %al\n  outb %al, $0x70\n"
        "  sgdt os_rm_pm_gdtr\n"
        "  sidt os_rm_pm_idtr\n"
        "  movl %cr0, %eax\n  movl %eax, os_rm_pm_cr0\n"
        "  movw %cs, os_rm_pm_sel\n"
        "  movw %ds, os_rm_pm_sel+2\n"
        "  movw %es, os_rm_pm_sel+4\n"
        "  movw %fs, os_rm_pm_sel+6\n"
        "  movw %gs, os_rm_pm_sel+8\n"
        "  movw %ss, os_rm_pm_sel+10\n"
        "  movl %esp, os_rm_pm_esp\n"
        "  lgdtl " OS_RM(os_rm_gdtr) "\n"
        "  ljmpl $0x18, $" OS_RM_S(OS_RM_AT) "\n"
        "os_rm_back:\n"
        "  movw $0x10, %ax\n"
        "  movw %ax, %ds\n  movw %ax, %es\n  movw %ax, %ss\n"
        "  movl os_rm_pm_cr0, %eax\n  movl %eax, %cr0\n"
        "  lgdtl os_rm_pm_gdtr\n"
        "  lidtl os_rm_pm_idtr\n"
        "  movw os_rm_pm_sel+4, %es\n"
        "  movw os_rm_pm_sel+6, %fs\n"
        "  movw os_rm_pm_sel+8, %gs\n"
        "  movw os_rm_pm_sel+10, %ss\n"
        "  movl os_rm_pm_esp, %esp\n"
        "  movzwl os_rm_pm_sel, %eax\n"
        "  pushl %eax\n  pushl $2f\n  lretl\n"
        "2:\n"
        "  movw os_rm_pm_sel+2, %ds\n"
        "  movb $0x0D, %al\n  outb %al, $0x70\n"
        "  popfl\n"
        "  popl %edi\n  popl %esi\n  popl %ebx\n  popl %ebp\n"
        "  ret\n");

extern const unsigned char os_rm_blob[], os_rm_blob_end[], os_rm_regs[], os_rm_int[];
void                       os_rm_switch(void);
extern char                _end[];
extern char                __kairo_start[] __attribute__((weak));
extern const unsigned char os_bios_booted __attribute__((weak));

static int os_rm_state; /* 0 before the first call, 1 ready, -1 no BIOS */

int os_bios_ready(void) {
    if (!os_rm_state) {
        uintptr_t lo = __kairo_start ? (uintptr_t)__kairo_start : (uintptr_t)os_rm_switch;
        int       ok = (!&os_bios_booted || os_bios_booted) && ((uintptr_t)_end <= OS_RM_AT || lo >= OS_RM_TOP)
              && os_rm_blob_end - os_rm_blob <= OS_RM_SP - 0x1000 - OS_RM_AT; /* under its 4 KiB of stack */
        if (ok) {
            memcpy((void *)(uintptr_t)OS_RM_AT, os_rm_blob, (size_t)(os_rm_blob_end - os_rm_blob));
        }
        os_rm_state = ok ? 1 : -1;
    }
    return os_rm_state > 0;
}

/* thread_rt.c's, with the scheduler: its interrupts handed to the BIOS and back */
__attribute__((weak)) void os_bios_irqs(int bios);

/* One `int vec` with the registers of legacy.hh's bios_regs: its first 28
 * bytes in, the 26 before `es` out. After os_bios_ready said yes. */
void os_bios_int32(unsigned int vec, void *regs) {
    unsigned char *low = (unsigned char *)(uintptr_t)OS_RM_AT;
    uint32_t       flags;
    memcpy(low + (os_rm_regs - os_rm_blob), regs, 28);
    low[os_rm_int - os_rm_blob + 1] = (unsigned char)vec;
    /* off from the first hand-over to the last: an interrupt between them
     * would reach protected mode on the BIOS's vectors */
    __asm__ volatile("pushfl; popl %0; cli" : "=r"(flags)::"memory");
    if (os_bios_irqs) {
        os_bios_irqs(1);
    }
    os_rm_switch();
    if (os_bios_irqs) {
        os_bios_irqs(0);
    }
    if (flags & 0x200) {
        __asm__ volatile("sti" ::: "memory");
    }
    memcpy(regs, low + (os_rm_regs - os_rm_blob), 26);
}
#endif
