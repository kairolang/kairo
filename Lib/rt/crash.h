/* --- The Kairo Project ----------------------------- Lib/rt/crash.h --- */
/*
 *   The one runtime entry of the crash family (PANIC.md §2.4, §2.8):
 *   `crash!()`, `unwrap!` on null, a checked `as` into a closed enum that
 *   misses, a script global read before its line ran, and the asserting
 *   downcast `p as *D` on the wrong dynamic type. Not a panic: nothing
 *   catches it and it is in no panic set.
 *
 *   It runs on a program that just proved itself wrong, so it assumes the
 *   worst -- frames mangled, the heap corrupt, a lock held -- and does only
 *   what a signal handler may: no stdio, no allocation, no locks, no Kairo
 *   code, nothing but async-signal-safe calls. The message arrives fully
 *   formed (the compiler bakes the text and its file:line:col into a
 *   literal; `crash!(s)` passes a string's data pointer and length, read
 *   once), so nothing is formatted here.
 *
 *     1. A re-entry guard: a crash while crashing (another thread, or a
 *        fault inside this function) skips the message and terminates.
 *     2. msg[0..min(len, KAIRO_RT_CRASH_MAX)) and a newline, ONE write(2)
 *        to fd 2 (nothing at all when len is 0), retried only on EINTR or
 *        a short write. A null msg is an empty one.
 *     3. SIGABRT back to SIG_DFL and unblocked, so no user handler runs on
 *        the broken state, then abort(): the process dies of SIGABRT.
 *     4. __builtin_trap() if abort() ever returns.
 *
 *   Per target: POSIX (Linux, macOS, BSD) all four steps. Windows: _write,
 *   then _exit(134), the status a shell shows for SIGABRT (UCRT's abort()
 *   would exit 3 and may raise a dialog). wasm/WASI: the
 *   write, no signals, abort() (which is a trap there).
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 */
#ifndef KAIRO_RT_CRASH_H
#define KAIRO_RT_CRASH_H

#include <stddef.h>

#ifndef KAIRO_RT_NOEXCEPT
/* Every Kairo function is noexcept, so a call from one into a runtime
 * function that is not gets a landing pad that calls std::terminate. Under
 * C (the runtime's own .c files) there is nothing to say. */
#ifdef __cplusplus
#define KAIRO_RT_NOEXCEPT noexcept
#else
#define KAIRO_RT_NOEXCEPT
#endif
#endif

/* The longest message written, in bytes; the rest is dropped. A corrupt
 * length must not turn the crash into a scan through memory. */
#define KAIRO_RT_CRASH_MAX 4096

/* The fatal signals a program's `@signal_handler` (the C function
 * kairo_signal_handler(msg, len, sig)) receives, on every target, numbered
 * as the builtin's SIGNAL is (Linux numbering) whatever the host calls them,
 * and the message each comes with.
 *
 * Hosted (POSIX, Windows): with KAIRO_RT_SIGNAL_HANDLER defined (the driver
 * defines it in a program with a `@signal_handler`) crash.c catches these
 * signals as the kernel raises them and calls the handler, on a stack of
 * its own on POSIX so a stack overflow reaches it too. Windows has no
 * SIGBUS.
 *
 * No operating system: the os layer's CPU exception vectors call the
 * handler the same way, with the table below (x86 vector, fault, signal,
 * message):
 *
 *     0   #DE divide error         KAIRO_RT_SIG_FPE   KAIRO_RT_FAULT_MSG_DE
 *     6   #UD invalid opcode       KAIRO_RT_SIG_ILL   KAIRO_RT_FAULT_MSG_UD
 *     13  #GP general protection   KAIRO_RT_SIG_SEGV  KAIRO_RT_FAULT_MSG_GP
 *     14  #PF page fault           KAIRO_RT_SIG_SEGV  KAIRO_RT_FAULT_MSG_PF
 *
 * len is the message's length without its terminator (sizeof - 1). A
 * vector stub runs the handler on a stack that is known good (an IST stack
 * on x86_64), never the faulting one. */
#define KAIRO_RT_SIG_ILL  4
#define KAIRO_RT_SIG_BUS  7
#define KAIRO_RT_SIG_FPE  8
#define KAIRO_RT_SIG_SEGV 11

#define KAIRO_RT_SIG_MSG_SEGV "kairo: segmentation fault (SIGSEGV)"
#define KAIRO_RT_SIG_MSG_BUS  "kairo: bus error (SIGBUS)"
#define KAIRO_RT_SIG_MSG_FPE  "kairo: arithmetic exception (SIGFPE)"
#define KAIRO_RT_SIG_MSG_ILL  "kairo: illegal instruction (SIGILL)"

#define KAIRO_RT_FAULT_MSG_DE "kairo: divide error (#DE)"
#define KAIRO_RT_FAULT_MSG_UD "kairo: invalid opcode (#UD)"
#define KAIRO_RT_FAULT_MSG_GP "kairo: general protection fault (#GP)"
#define KAIRO_RT_FAULT_MSG_PF "kairo: page fault (#PF)"

#ifdef __cplusplus
extern "C" {
#endif

/* See above. Never returns. */
__attribute__((noreturn)) void kairo_rt_crash(const unsigned char *msg, size_t len) KAIRO_RT_NOEXCEPT;
/* `__builtin_crash`: the same message, then _Exit(code). */
__attribute__((noreturn)) void kairo_rt_crash_exit(const unsigned char *msg, size_t len, int code) KAIRO_RT_NOEXCEPT;
/* `__builtin_signal`: the same message, then raise(sig) at its default action. */
__attribute__((noreturn)) void kairo_rt_signal(const unsigned char *msg, size_t len, int sig) KAIRO_RT_NOEXCEPT;
#if defined(__KAIRO_SYSTEM_STATIC_HEAP__)
/* Where the os layer supplies the runtime: masks interrupts and takes the
 * crash for the calling thread, or halts it when another thread has it.
 * The builtin's crash intrinsics call it before the program's handlers. */
void kairo_rt_crash_enter(void) KAIRO_RT_NOEXCEPT;
#endif

#ifdef __cplusplus
}
#endif

#endif
