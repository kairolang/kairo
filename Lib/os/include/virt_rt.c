/* --- The Kairo Project ---------------------- Lib/os/include/virt_rt.c --- *
 *
 *   The machine half of the runtime of an aarch64 or riscv64 program with
 *   no OS on QEMU's virt board (nolibc_rt.c has the rest):
 *
 *     console    os_virt_say writes to the board's UART: the PL011 at
 *                0x09000000 on aarch64, the NS16550 at 0x10000000 on
 *                riscv64. QEMU's needs no setup.
 *     power off  os_virt_off ends the run: PSCI SYSTEM_OFF through HVC on
 *                aarch64 (QEMU's own PSCI when it enters at EL1), the
 *                SiFive test device at 0x100000 on riscv64, which hands
 *                QEMU the status. If neither takes, the hart waits for good.
 *     crash      the crash family: the message and a newline to the UART,
 *                then the power off, with status 1 (riscv64 only).
 *     faults     os_virt_faults_install points the exception vectors
 *                (VBAR_EL1; mtvec and stvec) at a handler that calls
 *                os_fault (nolibc_rt.c) with rt/crash.h's message and
 *                signal for the cause.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

#include "rt/crash.h"

__attribute__((noreturn)) void os_fault(const unsigned char *msg, size_t len, int sig);

/* --- console ------------------------------------------------------------- */

#if defined(__aarch64__)

#define OS_PL011    0x09000000u
#define OS_PL011_FR 0x18u /* flag register; bit 5 is "transmit FIFO full" */

static void os_virt_putc(unsigned char c) {
    volatile uint32_t *fr = (volatile uint32_t *)(uintptr_t)(OS_PL011 + OS_PL011_FR);
    while (*fr & (1u << 5)) {
    }
    *(volatile uint32_t *)(uintptr_t)OS_PL011 = c;
}

#elif defined(__riscv)

#define OS_NS16550     0x10000000u
#define OS_NS16550_LSR 5u /* line status; bit 5 is "holding register empty" */

static void os_virt_putc(unsigned char c) {
    volatile uint8_t *lsr = (volatile uint8_t *)(uintptr_t)(OS_NS16550 + OS_NS16550_LSR);
    while (!(*lsr & (1u << 5))) {
    }
    *(volatile uint8_t *)(uintptr_t)OS_NS16550 = c;
}

#else
#error "virt_rt.c is the runtime of aarch64 and riscv64 with no OS"
#endif

void os_virt_say(const unsigned char *msg, size_t len) {
    for (size_t i = 0; i < len; ++i) {
        if (msg[i] == '\n') {
            os_virt_putc('\r');
        }
        os_virt_putc(msg[i]);
    }
}

/* The runtime's console (thread_rt.c's messages). */
void os_rt_say(const unsigned char *msg, size_t len) { os_virt_say(msg, len); }

/* --- power off ----------------------------------------------------------- */

__attribute__((noreturn)) void os_virt_off(int status) {
#if defined(__aarch64__)
    (void)status;
    register uint64_t x0 __asm__("x0") = 0x84000008u; /* PSCI SYSTEM_OFF */
    __asm__ volatile("hvc #0" : "+r"(x0)::"memory");
    for (;;) {
        __asm__ volatile("wfe");
    }
#else
    /* the test device: 0x5555 passes, (status << 16) | 0x3333 fails with it */
    volatile uint32_t *test = (volatile uint32_t *)(uintptr_t)0x100000u;
    *test                   = status == 0 ? 0x5555u : (((uint32_t)status & 0xFFFFu) << 16) | 0x3333u;
    for (;;) {
        __asm__ volatile("wfi");
    }
#endif
}

/* --- crash --------------------------------------------------------------- */

__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) {
    if (!msg) {
        len = 0;
    }
    if (len > KAIRO_RT_CRASH_MAX) {
        len = KAIRO_RT_CRASH_MAX;
    }
    os_virt_say(msg, len);
    os_virt_say((const unsigned char *)"\n", 1);
    os_virt_off(code);
}

__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) { kairo_rt_crash_exit(msg, len, 1); }

__attribute__((noreturn)) void kairo_rt_signal(const unsigned char *msg, size_t len, int sig) {
    kairo_rt_crash_exit(msg, len, 128 + sig);
}

/* --- faults -------------------------------------------------------------- */

/* The fault handler's stack; the vectors load its end. */
unsigned char os_virt_fault_stack[8192] __attribute__((aligned(16)));

#define OS_SAY_FAULT(m, sig)                                         \
    do {                                                             \
        static const char text[] = m;                                \
        os_fault((const unsigned char *)text, sizeof text - 1, sig); \
    } while (0)

#if defined(__aarch64__)

/* ESR_EL1's exception class: 0x00 an undefined instruction (udf), 0x3C a
 * brk (__builtin_trap), 0x20/0x21 an instruction abort, 0x24/0x25 a data
 * abort, 0x22 and 0x26 a misaligned PC or SP. */
__attribute__((noreturn, used)) void os_virt_fault(uint64_t esr) {
    uint64_t ec = (esr >> 26) & 0x3F;
    if (ec == 0x22 || ec == 0x26) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_BUS, KAIRO_RT_SIG_BUS);
    }
    if (ec == 0x20 || ec == 0x21 || ec == 0x24 || ec == 0x25) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_SEGV, KAIRO_RT_SIG_SEGV);
    }
    OS_SAY_FAULT(KAIRO_RT_SIG_MSG_ILL, KAIRO_RT_SIG_ILL);
}

/* The table: 16 entries of 128 bytes, 2 KiB aligned. Every entry takes the
 * fault the same way, on a stack of its own (the faulting code's SP may be
 * the fault), with the syndrome as the argument. */
__asm__(".section .text.os_virt_vectors, \"ax\"\n"
        ".balign 2048\n"
        "os_virt_vectors:\n"
        ".rept 16\n"
        "  .balign 128\n"
        "  adrp x9, os_virt_fault_stack + 8192\n"
        "  add x9, x9, :lo12:os_virt_fault_stack + 8192\n"
        "  mov sp, x9\n"
        "  mrs x0, esr_el1\n"
        "  b os_virt_fault\n"
        ".endr\n"
        ".text\n");

extern char os_virt_vectors[];

void os_virt_faults_install(void) {
    __asm__ volatile("msr vbar_el1, %0\n isb" ::"r"(os_virt_vectors) : "memory");
}

#else

/* mcause / scause, interrupts aside: 2 an illegal instruction (unimp, which
 * __builtin_trap is), 3 a breakpoint, 0/4/6 a misaligned access, 1/5/7 an
 * access fault, 12/13/15 a page fault. */
__attribute__((noreturn, used)) void os_virt_fault(uint64_t cause) {
    if (cause == 0 || cause == 4 || cause == 6) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_BUS, KAIRO_RT_SIG_BUS);
    }
    if (cause == 2 || cause == 3) {
        OS_SAY_FAULT(KAIRO_RT_SIG_MSG_ILL, KAIRO_RT_SIG_ILL);
    }
    OS_SAY_FAULT(KAIRO_RT_SIG_MSG_SEGV, KAIRO_RT_SIG_SEGV);
}

/* One handler per mode, 4-byte aligned (direct mode), each reading its own
 * cause register, on a stack of its own. */
__asm__(".section .text.os_virt_vectors, \"ax\"\n"
        ".balign 4\n"
        "os_virt_mtrap:\n"
        "  la sp, os_virt_fault_stack + 8192\n"
        "  csrr a0, mcause\n"
        "  j os_virt_fault\n"
        ".balign 4\n"
        "os_virt_strap:\n"
        "  la sp, os_virt_fault_stack + 8192\n"
        "  csrr a0, scause\n"
        "  j os_virt_fault\n"
        ".text\n");

extern char os_virt_mtrap[];
extern char os_virt_strap[];

/* stvec is writable from M-mode and S-mode alike. mtvec only from M-mode:
 * under an SBI firmware (S-mode) the write traps, and stvec, already set to
 * the instruction after it, takes that trap and goes on. */
void os_virt_faults_install(void) {
    __asm__ volatile("  la t0, 1f\n"
                     "  csrw stvec, t0\n"
                     "  csrw mtvec, %0\n"
                     "  .balign 4\n"
                     "1:\n"
                     "  csrw stvec, %1\n" ::"r"(os_virt_mtrap),
                     "r"(os_virt_strap)
                     : "t0", "memory");
}

#endif

