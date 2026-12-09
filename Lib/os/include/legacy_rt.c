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
