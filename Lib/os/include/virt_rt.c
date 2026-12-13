/* --- The Kairo Project ---------------------- Lib/os/include/virt_rt.c --- *
 *
 *   The machine half of the runtime of an aarch64 or riscv64 program with
 *   no OS on QEMU's virt board (nolibc_rt.c has the rest):
 *
 *     console    os_virt_say writes to the UART the device tree names
 *                (os_virt_set_uart, from the start code), else the board's
 *                (board_uart.h).
 *     power off  os_virt_off ends the run: PSCI SYSTEM_OFF through HVC on
 *                aarch64 (QEMU's own PSCI when it enters at EL1), the
 *                SiFive test device at 0x100000 on riscv64, which hands
 *                QEMU the status. If neither takes, the hart waits for good.
 *     crash      the crash family: the message and a newline to the UART,
 *                then the power off, with status 1 (riscv64 only).
 *     traps      the vectors of armrv_trap.h: faults reach os_fault
 *                (nolibc_rt.c), interrupts the scheduler (thread_rt.c).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stddef.h>
#include <stdint.h>

#include "armrv_trap.h"
#include "rt/crash.h"

void kairo_rt_crash_enter(void);

/* --- console ------------------------------------------------------------- */

#include "board_uart.h"

static struct os_uart os_virt_uart;

void os_virt_set_uart(const void *fdt) {
    if (!os_uart_fdt(fdt, &os_virt_uart)) {
        os_virt_uart = os_uart_board();
    }
}

void os_virt_say(const unsigned char *msg, size_t len) {
    if (os_virt_uart.kind == OS_UART_NONE) {
        os_virt_uart = os_uart_board();
    }
    os_uart_write(&os_virt_uart, msg, len);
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

/* Entered after kairo_rt_crash_enter (nolibc_rt.c), which the builtin calls
 * first and these again: with more than one core, one report. */
__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) {
    kairo_rt_crash_enter();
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
