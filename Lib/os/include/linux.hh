/* --- The Kairo Project ------------------- Lib/os/include/linux.hh --- *
 *
 *   The C++ side of os::linux: the syscall primitive per arch, the
 *   kernel-ABI structs whose libc layout differs from the kernel's, ioctl
 *   numbers, function-like macros as functions, and the kernel constants a
 *   libc may lack. Header-only, everything in namespace os.
 *
 *   Only libc headers are included, never <linux/...> or <asm/...>: every
 *   ffi header of a build is parsed in one union, and uapi and libc headers
 *   redefine each other's structs. Kernel structs are written out here and
 *   pinned by static_assert, so a layout drift fails the build.
 *
 *   Kernel citations are paths in the Linux source tree (7.0); the ABI they
 *   describe is fixed, so any release at or after the minimum agrees.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__linux__)

#include "posix.hh"

#include <dirent.h>
#include <dlfcn.h>
#include <fcntl.h>
#include <netdb.h>
#include <netinet/in.h>
#include <netinet/tcp.h>
#include <poll.h>
#include <pthread.h>
#include <sched.h>
#include <signal.h>
#include <spawn.h>
#include <stddef.h>
#include <stdint.h>
#include <stdlib.h>
#include <sys/auxv.h>
#include <sys/epoll.h>
#include <sys/eventfd.h>
#include <sys/file.h>
#include <sys/ioctl.h>
#include <sys/mman.h>
#include <sys/random.h>
#include <sys/resource.h>
#include <sys/socket.h>
#include <sys/stat.h>
#include <sys/syscall.h>
#include <sys/sysinfo.h>
#include <sys/timerfd.h>
#include <sys/types.h>
#include <sys/uio.h>
#if defined(__riscv) && __has_include(<asm/hwprobe.h>)
#include <asm/hwcap.h>
#include <asm/hwprobe.h>
#endif
#include <sys/un.h>
#include <sys/utsname.h>
#include <sys/wait.h>
#include <termios.h>
#include <time.h>
#include <unistd.h>

#include "linux_values.hh"
namespace os {

/* ---------------------------------------------------------------------------
 * The syscall primitive
 *
 * rawN(nr, a0..aN-1) traps into the kernel and returns its result, normalized
 * to one convention on every arch: -4095..-1 is -errno, anything else is
 * success. No errno write, no EINTR retry: policy belongs to sys. sysN is
 * rawN for a number the target has; a negative number (one the target's
 * headers lack, nr.k's -1) is -ENOSYS without a trap, since an unknown
 * number is SIGILL on arm rather than ENOSYS.
 *
 * sarg is the width of a syscall register. It is `long` everywhere except
 * x32, where registers are 64-bit and `long` is 32: a pointer above 2 GiB
 * must reach the kernel zero-extended, which a 32-bit `long` cannot carry.
 * OS_SARG_BITS is that width.
 *
 * The register conventions are syscall(2), "Architecture calling
 * conventions", checked against each arch's entry code in the kernel and
 * against musl's arch/<arch>/syscall_arch.h.
 * ------------------------------------------------------------------------ */

#if defined(__x86_64__)

/* x86_64 and x32: `syscall`, nr in rax, args rdi rsi rdx r10 r8 r9, result in
 * rax as -errno; the instruction itself writes rcx (return rip) and r11
 * (rflags) (arch/x86/entry/entry_64.S). x32 is the same trap with
 * __X32_SYSCALL_BIT in the number, which its headers' numbers carry, and with
 * 64-bit registers under a 32-bit `long`. */
#if defined(__ILP32__)
using sarg = long long;
#else
using sarg = long;
#endif
#define OS_SARG_BITS 64

inline sarg raw0(sarg n) {
    sarg r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n) : "rcx", "r11", "memory");
    return r;
}
inline sarg raw1(sarg n, sarg a) {
    sarg r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a) : "rcx", "r11", "memory");
    return r;
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    sarg r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b) : "rcx", "r11", "memory");
    return r;
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    sarg r;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c) : "rcx", "r11", "memory");
    return r;
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    sarg r;
    register sarg r10 __asm__("r10") = d;
    __asm__ volatile("syscall" : "=a"(r) : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10) : "rcx", "r11", "memory");
    return r;
}
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    sarg r;
    register sarg r10 __asm__("r10") = d;
    register sarg r8 __asm__("r8") = e;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8)
                     : "rcx", "r11", "memory");
    return r;
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    sarg r;
    register sarg r10 __asm__("r10") = d;
    register sarg r8 __asm__("r8") = e;
    register sarg r9 __asm__("r9") = f;
    __asm__ volatile("syscall"
                     : "=a"(r)
                     : "a"(n), "D"(a), "S"(b), "d"(c), "r"(r10), "r"(r8), "r"(r9)
                     : "rcx", "r11", "memory");
    return r;
}

#elif defined(__i386__)

/* i386: `int $0x80`, nr in eax, args ebx ecx edx esi edi ebp, result in eax
 * as -errno (arch/x86/entry/entry_32.S, the INT $0x80 entry). ebp is the
 * frame pointer, which no constraint may name: the sixth argument is pushed,
 * loaded into ebp for the trap alone, and the caller's ebp is popped back. The
 * push comes first, so an esp- or ebp-relative operand is read before either
 * moves. A 64-bit argument takes the next two slots, low word first, with no
 * even-slot rule. */
using sarg = long;
#define OS_SARG_BITS 32

inline sarg raw0(sarg n) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n) : "memory");
    return r;
}
inline sarg raw1(sarg n, sarg a) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a) : "memory");
    return r;
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b) : "memory");
    return r;
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b), "d"(c) : "memory");
    return r;
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b), "d"(c), "S"(d) : "memory");
    return r;
}
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    sarg r;
    __asm__ volatile("int $0x80" : "=a"(r) : "a"(n), "b"(a), "c"(b), "d"(c), "S"(d), "D"(e) : "memory");
    return r;
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    sarg r;
    __asm__ volatile("pushl %7\n\t"
                     "pushl %%ebp\n\t"
                     "movl 4(%%esp), %%ebp\n\t"
                     "int $0x80\n\t"
                     "popl %%ebp\n\t"
                     "addl $4, %%esp"
                     : "=a"(r)
                     : "a"(n), "b"(a), "c"(b), "d"(c), "S"(d), "D"(e), "g"(f)
                     : "memory");
    return r;
}

#elif defined(__arm__) && defined(__thumb__)

/* arm EABI in Thumb code: `svc 0`, nr in r7, args r0-r5, result in r0 as
 * -errno (arch/arm/kernel/entry-common.S vector_swi: "EABI user space always
 * put syscall number into scno (r7)"). Thumb code keeps its frame pointer in
 * r7, which no constraint may then name, so the number travels in any
 * register and is swapped into r7 for the trap alone. Every register but r0
 * survives the trap. OS_PAIR_ALIGNED: below. */
using sarg = long;
#define OS_SARG_BITS 32
#define OS_PAIR_ALIGNED 1

#define OS_ARM_THUMB_SVC(...)                                                                   \
    sarg keep;                                                                                   \
    __asm__ volatile("mov %1, r7\n\tmov r7, %2\n\tsvc 0\n\tmov r7, %1"                           \
                     : "+r"(r0), "=&r"(keep)                                                     \
                     : "r"(n)__VA_ARGS__                                                         \
                     : "memory");                                                                \
    return r0

inline sarg raw0(sarg n) {
    register sarg r0 __asm__("r0") = 0;
    OS_ARM_THUMB_SVC();
}
inline sarg raw1(sarg n, sarg a) {
    register sarg r0 __asm__("r0") = a;
    OS_ARM_THUMB_SVC();
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    register sarg r0 __asm__("r0") = a;
    register sarg r1 __asm__("r1") = b;
    OS_ARM_THUMB_SVC(, "r"(r1));
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    register sarg r0 __asm__("r0") = a;
    register sarg r1 __asm__("r1") = b;
    register sarg r2 __asm__("r2") = c;
    OS_ARM_THUMB_SVC(, "r"(r1), "r"(r2));
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    register sarg r0 __asm__("r0") = a;
    register sarg r1 __asm__("r1") = b;
    register sarg r2 __asm__("r2") = c;
    register sarg r3 __asm__("r3") = d;
    OS_ARM_THUMB_SVC(, "r"(r1), "r"(r2), "r"(r3));
}
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    register sarg r0 __asm__("r0") = a;
    register sarg r1 __asm__("r1") = b;
    register sarg r2 __asm__("r2") = c;
    register sarg r3 __asm__("r3") = d;
    register sarg r4 __asm__("r4") = e;
    OS_ARM_THUMB_SVC(, "r"(r1), "r"(r2), "r"(r3), "r"(r4));
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    register sarg r0 __asm__("r0") = a;
    register sarg r1 __asm__("r1") = b;
    register sarg r2 __asm__("r2") = c;
    register sarg r3 __asm__("r3") = d;
    register sarg r4 __asm__("r4") = e;
    register sarg r5 __asm__("r5") = f;
    OS_ARM_THUMB_SVC(, "r"(r1), "r"(r2), "r"(r3), "r"(r4), "r"(r5));
}
#undef OS_ARM_THUMB_SVC

#elif defined(__arm__) || defined(__aarch64__) || defined(__riscv) || defined(__loongarch__) || defined(__s390x__)

/* The arches whose trap leaves every register but the result's untouched,
 * so one register-variable form fits them all: the number in OS_RN, the
 * arguments in OS_RA..OS_RF, the result back in OS_RA as -errno.
 *
 *   arm EABI (A32)  svc 0     nr r7  args r0-r5   arch/arm/kernel/entry-common.S
 *   aarch64         svc 0     nr x8  args x0-x5   arch/arm64/kernel/syscall.c
 *   riscv32/64      ecall     nr a7  args a0-a5   arch/riscv/kernel/traps.c
 *   loongarch64     syscall 0 nr a7  args a0-a5   arch/loongarch/kernel/syscall.c
 *   s390x           svc 0     nr r1  args r2-r7   arch/s390/kernel/syscall.c
 *
 * loongarch's entry uses t0-t8 before it saves anything and does not restore
 * them (arch/loongarch/kernel/entry.S handle_syscall): they are clobbered. */
#if defined(__arm__)
using sarg = long;
#define OS_SARG_BITS 32
#define OS_PAIR_ALIGNED 1
#define OS_TRAP "svc 0"
#define OS_RN "r7"
#define OS_RA "r0"
#define OS_RB "r1"
#define OS_RC "r2"
#define OS_RD "r3"
#define OS_RE "r4"
#define OS_RF "r5"
#define OS_CLOBBER "memory"
#elif defined(__aarch64__)
using sarg = long;
#define OS_SARG_BITS 64
#define OS_TRAP "svc 0"
#define OS_RN "x8"
#define OS_RA "x0"
#define OS_RB "x1"
#define OS_RC "x2"
#define OS_RD "x3"
#define OS_RE "x4"
#define OS_RF "x5"
#define OS_CLOBBER "memory", "cc"
#elif defined(__riscv)
/* riscv32 passes a 64-bit argument in the next two slots, low word first,
 * with no even-slot rule (the RISC-V calling convention, which the kernel's
 * syscall functions are compiled to). */
using sarg = long;
/* a literal, not __riscv_xlen: NAME! reads OS_SARG_BITS (nr.k) and does not
 * see the compiler's predefined macros inside another macro's body */
#if __riscv_xlen == 64
#define OS_SARG_BITS 64
#else
#define OS_SARG_BITS 32
#endif
#define OS_TRAP "ecall"
#define OS_RN "a7"
#define OS_RA "a0"
#define OS_RB "a1"
#define OS_RC "a2"
#define OS_RD "a3"
#define OS_RE "a4"
#define OS_RF "a5"
#define OS_CLOBBER "memory"
#elif defined(__loongarch__)
using sarg = long;
#define OS_SARG_BITS 64
#define OS_TRAP "syscall 0"
#define OS_RN "$a7"
#define OS_RA "$a0"
#define OS_RB "$a1"
#define OS_RC "$a2"
#define OS_RD "$a3"
#define OS_RE "$a4"
#define OS_RF "$a5"
#define OS_CLOBBER "$t0", "$t1", "$t2", "$t3", "$t4", "$t5", "$t6", "$t7", "$t8", "memory"
#else
using sarg = long;
#define OS_SARG_BITS 64
#define OS_TRAP "svc 0"
#define OS_RN "r1"
#define OS_RA "r2"
#define OS_RB "r3"
#define OS_RC "r4"
#define OS_RD "r5"
#define OS_RE "r6"
#define OS_RF "r7"
#define OS_CLOBBER "memory", "cc"
#endif

inline sarg raw0(sarg n) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA);
    __asm__ volatile(OS_TRAP : "=r"(ra) : "r"(rn) : OS_CLOBBER);
    return ra;
}
inline sarg raw1(sarg n, sarg a) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn) : OS_CLOBBER);
    return ra;
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    register sarg rb __asm__(OS_RB) = b;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn), "r"(rb) : OS_CLOBBER);
    return ra;
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    register sarg rb __asm__(OS_RB) = b;
    register sarg rc __asm__(OS_RC) = c;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn), "r"(rb), "r"(rc) : OS_CLOBBER);
    return ra;
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    register sarg rb __asm__(OS_RB) = b;
    register sarg rc __asm__(OS_RC) = c;
    register sarg rd __asm__(OS_RD) = d;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn), "r"(rb), "r"(rc), "r"(rd) : OS_CLOBBER);
    return ra;
}
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    register sarg rb __asm__(OS_RB) = b;
    register sarg rc __asm__(OS_RC) = c;
    register sarg rd __asm__(OS_RD) = d;
    register sarg re __asm__(OS_RE) = e;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn), "r"(rb), "r"(rc), "r"(rd), "r"(re) : OS_CLOBBER);
    return ra;
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    register sarg rn __asm__(OS_RN) = n;
    register sarg ra __asm__(OS_RA) = a;
    register sarg rb __asm__(OS_RB) = b;
    register sarg rc __asm__(OS_RC) = c;
    register sarg rd __asm__(OS_RD) = d;
    register sarg re __asm__(OS_RE) = e;
    register sarg rf __asm__(OS_RF) = f;
    __asm__ volatile(OS_TRAP : "+r"(ra) : "r"(rn), "r"(rb), "r"(rc), "r"(rd), "r"(re), "r"(rf) : OS_CLOBBER);
    return ra;
}
#undef OS_TRAP
#undef OS_RN
#undef OS_RA
#undef OS_RB
#undef OS_RC
#undef OS_RD
#undef OS_RE
#undef OS_RF
#undef OS_CLOBBER

#elif defined(__powerpc__)

/* powerpc, powerpc64 and powerpc64le: `sc`, nr in r0, args r3-r8, result in
 * r3. A failing call returns with cr0.SO set and a POSITIVE errno in r3
 * (arch/powerpc/kernel/interrupt.c syscall_exit_prepare: "r3 = -r3; ... Set
 * SO bit in CR"), so the trap is followed by a branch that negates r3 only
 * when SO is set. r0, r3-r12, cr0, ctr and xer are volatile across `sc`;
 * lr, cr1 and cr5-7 are not (Documentation/arch/powerpc/syscall64-abi.rst;
 * ppc32 returns through the same syscall_exit_prepare). OS_PAIR_ALIGNED on
 * ppc32: below. */
using sarg = long;
#if defined(__powerpc64__)
#define OS_SARG_BITS 64
#else
#define OS_SARG_BITS 32
#define OS_PAIR_ALIGNED 1
#endif
#define OS_PPC_SC "sc\n\tbns+ 1f\n\tneg %1, %1\n1:"
#define OS_PPC_CLOBBER "memory", "cr0", "ctr", "xer", "r9", "r10", "r11", "r12"

inline sarg raw0(sarg n) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3");
    __asm__ volatile(OS_PPC_SC : "+r"(r0), "=r"(r3) : : OS_PPC_CLOBBER, "r4", "r5", "r6", "r7", "r8");
    return r3;
}
inline sarg raw1(sarg n, sarg a) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    __asm__ volatile(OS_PPC_SC : "+r"(r0), "+r"(r3) : : OS_PPC_CLOBBER, "r4", "r5", "r6", "r7", "r8");
    return r3;
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    register sarg r4 __asm__("r4") = b;
    __asm__ volatile(OS_PPC_SC : "+r"(r0), "+r"(r3), "+r"(r4) : : OS_PPC_CLOBBER, "r5", "r6", "r7", "r8");
    return r3;
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    register sarg r4 __asm__("r4") = b;
    register sarg r5 __asm__("r5") = c;
    __asm__ volatile(OS_PPC_SC : "+r"(r0), "+r"(r3), "+r"(r4), "+r"(r5) : : OS_PPC_CLOBBER, "r6", "r7", "r8");
    return r3;
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    register sarg r4 __asm__("r4") = b;
    register sarg r5 __asm__("r5") = c;
    register sarg r6 __asm__("r6") = d;
    __asm__ volatile(OS_PPC_SC
                     : "+r"(r0), "+r"(r3), "+r"(r4), "+r"(r5), "+r"(r6)
                     :
                     : OS_PPC_CLOBBER, "r7", "r8");
    return r3;
}
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    register sarg r4 __asm__("r4") = b;
    register sarg r5 __asm__("r5") = c;
    register sarg r6 __asm__("r6") = d;
    register sarg r7 __asm__("r7") = e;
    __asm__ volatile(OS_PPC_SC
                     : "+r"(r0), "+r"(r3), "+r"(r4), "+r"(r5), "+r"(r6), "+r"(r7)
                     :
                     : OS_PPC_CLOBBER, "r8");
    return r3;
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    register sarg r0 __asm__("r0") = n;
    register sarg r3 __asm__("r3") = a;
    register sarg r4 __asm__("r4") = b;
    register sarg r5 __asm__("r5") = c;
    register sarg r6 __asm__("r6") = d;
    register sarg r7 __asm__("r7") = e;
    register sarg r8 __asm__("r8") = f;
    __asm__ volatile(OS_PPC_SC
                     : "+r"(r0), "+r"(r3), "+r"(r4), "+r"(r5), "+r"(r6), "+r"(r7), "+r"(r8)
                     :
                     : OS_PPC_CLOBBER);
    return r3;
}
#undef OS_PPC_SC
#undef OS_PPC_CLOBBER

#elif defined(__mips__) && (_MIPS_SIM == _ABIO32 || _MIPS_SIM == _ABI64)

/* mips o32 and n64: `syscall`, nr in v0 ($2), args a0-a3 ($4-$7), result in
 * v0. A failing call returns with a3 set to 1 and a POSITIVE errno in v0
 * (arch/mips/kernel/scall32-o32.S and scall64-n64.S after the call: "set
 * error flag", "negu v0"), so a3 is an output too. o32 reads arguments 5 and
 * 6 from 16($sp) and 20($sp) of the user stack ("argument #5 from usp") and
 * wants 32 bytes there; n64 takes them in a4/a5 ($8, $9). An interrupted call
 * is restarted by restoring v0 and a3 and re-executing the `syscall`
 * instruction itself (arch/mips/kernel/signal.c), so v0 need not be loaded
 * right before it. at, v1, $8-$15, t8, t9, hi and lo are not preserved.
 * OS_PAIR_ALIGNED on o32: below. */
using sarg = long;
#if _MIPS_SIM == _ABIO32
#define OS_SARG_BITS 32
#define OS_PAIR_ALIGNED 1
#else
#define OS_SARG_BITS 64
#endif
#if __mips_isa_rev >= 6
#define OS_MIPS_CLOBBER "$1", "$3", "$10", "$11", "$12", "$13", "$14", "$15", "$24", "$25", "memory"
#else
#define OS_MIPS_CLOBBER "$1", "$3", "$10", "$11", "$12", "$13", "$14", "$15", "$24", "$25", "hi", "lo", "memory"
#endif

inline sarg raw0(sarg n) {
    register sarg v0 __asm__("$2") = n;
    register sarg a3 __asm__("$7");
    __asm__ volatile("syscall" : "+r"(v0), "=r"(a3) : : OS_MIPS_CLOBBER, "$8", "$9");
    return a3 ? -v0 : v0;
}
inline sarg raw1(sarg n, sarg a) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a3 __asm__("$7");
    __asm__ volatile("syscall" : "+r"(v0), "=r"(a3), "+r"(a0) : : OS_MIPS_CLOBBER, "$8", "$9");
    return a3 ? -v0 : v0;
}
inline sarg raw2(sarg n, sarg a, sarg b) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a1 __asm__("$5") = b;
    register sarg a3 __asm__("$7");
    __asm__ volatile("syscall" : "+r"(v0), "=r"(a3), "+r"(a0), "+r"(a1) : : OS_MIPS_CLOBBER, "$8", "$9");
    return a3 ? -v0 : v0;
}
inline sarg raw3(sarg n, sarg a, sarg b, sarg c) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a1 __asm__("$5") = b;
    register sarg a2 __asm__("$6") = c;
    register sarg a3 __asm__("$7");
    __asm__ volatile("syscall"
                     : "+r"(v0), "=r"(a3), "+r"(a0), "+r"(a1), "+r"(a2)
                     :
                     : OS_MIPS_CLOBBER, "$8", "$9");
    return a3 ? -v0 : v0;
}
inline sarg raw4(sarg n, sarg a, sarg b, sarg c, sarg d) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a1 __asm__("$5") = b;
    register sarg a2 __asm__("$6") = c;
    register sarg a3 __asm__("$7") = d;
    __asm__ volatile("syscall"
                     : "+r"(v0), "+r"(a3), "+r"(a0), "+r"(a1), "+r"(a2)
                     :
                     : OS_MIPS_CLOBBER, "$8", "$9");
    return a3 ? -v0 : v0;
}
#if _MIPS_SIM == _ABIO32
#define OS_MIPS_SC5 "addiu $sp, $sp, -32\n\tsw $8, 16($sp)\n\tsyscall\n\taddiu $sp, $sp, 32"
#define OS_MIPS_SC6 "addiu $sp, $sp, -32\n\tsw $8, 16($sp)\n\tsw $9, 20($sp)\n\tsyscall\n\taddiu $sp, $sp, 32"
#else
#define OS_MIPS_SC5 "syscall"
#define OS_MIPS_SC6 "syscall"
#endif
inline sarg raw5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a1 __asm__("$5") = b;
    register sarg a2 __asm__("$6") = c;
    register sarg a3 __asm__("$7") = d;
    register sarg a4 __asm__("$8") = e;
    __asm__ volatile(OS_MIPS_SC5
                     : "+r"(v0), "+r"(a3), "+r"(a0), "+r"(a1), "+r"(a2), "+r"(a4)
                     :
                     : OS_MIPS_CLOBBER, "$9");
    return a3 ? -v0 : v0;
}
inline sarg raw6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    register sarg v0 __asm__("$2") = n;
    register sarg a0 __asm__("$4") = a;
    register sarg a1 __asm__("$5") = b;
    register sarg a2 __asm__("$6") = c;
    register sarg a3 __asm__("$7") = d;
    register sarg a4 __asm__("$8") = e;
    register sarg a5 __asm__("$9") = f;
    __asm__ volatile(OS_MIPS_SC6
                     : "+r"(v0), "+r"(a3), "+r"(a0), "+r"(a1), "+r"(a2), "+r"(a4), "+r"(a5)
                     :
                     : OS_MIPS_CLOBBER);
    return a3 ? -v0 : v0;
}
#undef OS_MIPS_SC5
#undef OS_MIPS_SC6
#undef OS_MIPS_CLOBBER

#else
#error "os: no syscall primitive for this Linux arch"
#endif

/* A size or a pointer reaches the kernel zero-extended to the register. Only
 * x32 widens (32-bit size_t, 64-bit sarg), where a sign-extended size or
 * address above 2 GiB would read as a huge or negative value. */
inline sarg zext(size_t x) { return (sarg)x; }

inline sarg sys0(sarg n) { return n < 0 ? -ENOSYS : raw0(n); }
inline sarg sys1(sarg n, sarg a) { return n < 0 ? -ENOSYS : raw1(n, a); }
inline sarg sys2(sarg n, sarg a, sarg b) { return n < 0 ? -ENOSYS : raw2(n, a, b); }
inline sarg sys3(sarg n, sarg a, sarg b, sarg c) { return n < 0 ? -ENOSYS : raw3(n, a, b, c); }
inline sarg sys4(sarg n, sarg a, sarg b, sarg c, sarg d) { return n < 0 ? -ENOSYS : raw4(n, a, b, c, d); }
inline sarg sys5(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e) {
    return n < 0 ? -ENOSYS : raw5(n, a, b, c, d, e);
}
inline sarg sys6(sarg n, sarg a, sarg b, sarg c, sarg d, sarg e, sarg f) {
    return n < 0 ? -ENOSYS : raw6(n, a, b, c, d, e, f);
}

/* ---------------------------------------------------------------------------
 * Numbers from 424 up
 *
 * From pidfd_send_signal (424, Linux 5.1) on, a syscall has one number on
 * every arch plus the ABI's base: 4000 on mips o32, 5000 on n64, 6000 on n32
 * (__NR_Linux), the x32 bit on x32, 0 elsewhere (each arch's syscall table,
 * arch/<arch>/kernel/syscalls/ and the generic one). A libc whose kernel headers predate
 * a call (glibc 2.31's lack close_range, faccessat2, epoll_pwait2) still gets
 * the number from here; where the headers have it, the assert pins the rule.
 * ------------------------------------------------------------------------ */

#if defined(__mips__) && _MIPS_SIM == _ABIO32
constexpr long nr_base = 4000;
#elif defined(__mips__) && _MIPS_SIM == _ABI64
constexpr long nr_base = 5000;
#elif defined(__mips__) && _MIPS_SIM == _ABIN32
constexpr long nr_base = 6000;
#elif defined(__x86_64__) && defined(__ILP32__)
constexpr long nr_base = 0x40000000;
#else
constexpr long nr_base = 0;
#endif

constexpr long nr_pidfd_send_signal = nr_base + 424;
constexpr long nr_pidfd_open = nr_base + 434;
constexpr long nr_close_range = nr_base + 436;
constexpr long nr_faccessat2 = nr_base + 439;
constexpr long nr_epoll_pwait2 = nr_base + 441;

#if defined(__NR_pidfd_send_signal)
static_assert(__NR_pidfd_send_signal == nr_pidfd_send_signal, "unified syscall numbers");
#endif
#if defined(__NR_pidfd_open)
static_assert(__NR_pidfd_open == nr_pidfd_open, "unified syscall numbers");
#endif
#if defined(__NR_close_range)
static_assert(__NR_close_range == nr_close_range, "unified syscall numbers");
#endif
#if defined(__NR_faccessat2)
static_assert(__NR_faccessat2 == nr_faccessat2, "unified syscall numbers");
#endif
#if defined(__NR_epoll_pwait2)
static_assert(__NR_epoll_pwait2 == nr_epoll_pwait2, "unified syscall numbers");
#endif

/* ---------------------------------------------------------------------------
 * 64-bit arguments
 *
 * A 64-bit argument (a file offset or length) takes one register where sarg is
 * 64-bit. On a 32-bit arch it takes two, low word first on little-endian and
 * high word first on big-endian. On arm EABI, mips o32 and ppc32 the pair
 * must start on an even argument slot, so a padding slot is inserted before a
 * pair that would start on an odd one (OS_PAIR_ALIGNED): syscall(2),
 * "Architecture-specific requirements", says "a 64-bit value (e.g., long
 * long) must be aligned to an even register pair" on ARM EABI and the same of
 * MIPS O32 and 32-bit PowerPC. It is those ABIs' C calling convention, which
 * the kernel's syscall functions are compiled to; i386 and riscv32 have no
 * such rule. Every wrapper that passes one goes through push64, so the rule
 * lives in one place.
 * ------------------------------------------------------------------------ */

struct args {
    sarg v[6];
    int n;
};

inline void push(args &a, sarg x) { a.v[a.n++] = x; }

inline void push64(args &a, long long x) {
#if OS_SARG_BITS == 64
    push(a, (sarg)x);
#else
#if defined(OS_PAIR_ALIGNED)
    if (a.n & 1)
        push(a, 0);
#endif
    unsigned long long u = (unsigned long long)x;
#if defined(__BIG_ENDIAN__) || (defined(__BYTE_ORDER__) && __BYTE_ORDER__ == __ORDER_BIG_ENDIAN__)
    push(a, (sarg)(u >> 32));
    push(a, (sarg)(u & 0xffffffffu));
#else
    push(a, (sarg)(u & 0xffffffffu));
    push(a, (sarg)(u >> 32));
#endif
#endif
}

inline sarg call(sarg nr, const args &a) {
    switch (a.n) {
    case 0: return sys0(nr);
    case 1: return sys1(nr, a.v[0]);
    case 2: return sys2(nr, a.v[0], a.v[1]);
    case 3: return sys3(nr, a.v[0], a.v[1], a.v[2]);
    case 4: return sys4(nr, a.v[0], a.v[1], a.v[2], a.v[3]);
    case 5: return sys5(nr, a.v[0], a.v[1], a.v[2], a.v[3], a.v[4]);
    default: return sys6(nr, a.v[0], a.v[1], a.v[2], a.v[3], a.v[4], a.v[5]);
    }
}

/* (fd, x, 64-bit): ftruncate64 */
inline sarg sys_ll1(sarg nr, sarg a0, long long a1) {
    args a{};
    push(a, a0);
    push64(a, a1);
    return call(nr, a);
}
/* (fd, x, y, 64-bit): pread64, pwrite64 */
inline sarg sys_ll3(sarg nr, sarg a0, sarg a1, sarg a2, long long a3) {
    args a{};
    push(a, a0);
    push(a, a1);
    push(a, a2);
    push64(a, a3);
    return call(nr, a);
}
/* (fd, x, 64-bit, 64-bit): fallocate */
inline sarg sys_ll23(sarg nr, sarg a0, sarg a1, long long a2, long long a3) {
    args a{};
    push(a, a0);
    push(a, a1);
    push64(a, a2);
    push64(a, a3);
    return call(nr, a);
}
/* preadv2/pwritev2 take the offset as two explicit longs, low then high, on
 * every arch and in either byte order, with no slot alignment
 * (fs/read_write.c, pos_from_hilo). On a 64-bit arch the high half is 0. */
inline sarg sys_hilo(sarg nr, sarg fd, sarg iov, sarg cnt, long long off, sarg flags) {
    unsigned long long u = (unsigned long long)off;
#if defined(__x86_64__) && defined(__ILP32__)
    /* x32's preadv2/pwritev2 are compat_sys_p{read,write}v64v2: five
     * arguments, the offset in one register (fs/read_write.c; syscall(2)
     * note 5 on x32). */
    return sys5(nr, fd, iov, cnt, (sarg)u, flags);
#elif OS_SARG_BITS == 64
    return sys6(nr, fd, iov, cnt, (sarg)u, 0, flags);
#else
    return sys6(nr, fd, iov, cnt, (sarg)(u & 0xffffffffu), (sarg)(u >> 32), flags);
#endif
}

/* mmap with a 64-bit file offset. 32-bit arches have mmap2, whose offset is in
 * 4096-byte units on every arch here (mmap2(2); musl src/mman/mmap.c UNIT);
 * an offset that is not a multiple of 4096 is -EINVAL, as the kernel's own
 * check would make it. s390x's mmap is old_mmap and takes its six arguments
 * through a pointer to an array (arch/s390/kernel/syscalls/syscall.tbl: 90;
 * musl arch/s390x/syscall_arch.h:64). */
#if defined(__NR_mmap2) && OS_SARG_BITS == 32
constexpr long nr_mmap = __NR_mmap2;
#else
constexpr long nr_mmap = __NR_mmap;
#endif
inline sarg sys_mmap(sarg addr, sarg len, sarg prot, sarg flags, sarg fd, long long off) {
#if defined(__NR_mmap2) && OS_SARG_BITS == 32
    if (off & 4095)
        return -EINVAL;
    return sys6(nr_mmap, addr, len, prot, flags, fd, (sarg)((unsigned long long)off >> 12));
#elif defined(__s390x__)
    long a[6] = {addr, len, prot, flags, fd, (long)off};
    return sys1(nr_mmap, (sarg)a);
#else
    return sys6(nr_mmap, addr, len, prot, flags, fd, (sarg)off);
#endif
}

/* openat's flags. Native sys_openat ORs in O_LARGEFILE when
 * force_o_largefile(); a 32-bit task (a 32-bit kernel with
 * ARCH_32BIT_OFF_T, or compat_sys_openat on a 64-bit one) gets only what it
 * passes, and I/O past 2 GiB then fails with EFBIG (fs/open.c,
 * include/linux/fcntl.h). The libc's O_LARGEFILE is the arch's kernel bit
 * (arch/<arch>/include/uapi/asm/fcntl.h); musl ORs it into every open. */
inline sarg open_flags(sarg flags) {
#if OS_SARG_BITS == 32
    return flags | O_LARGEFILE;
#else
    return flags;
#endif
}

/* lseek with a 64-bit offset and result. 32-bit arches have _llseek
 * (llseek in the asm-generic table): offset as (high, low) in that order on
 * either byte order, result through a pointer (fs/read_write.c). */
#if OS_SARG_BITS == 32 && defined(__NR__llseek)
#define OS_LLSEEK 1
constexpr long nr_lseek = __NR__llseek;
#elif OS_SARG_BITS == 32 && defined(__NR_llseek)
#define OS_LLSEEK 1
constexpr long nr_lseek = __NR_llseek;
#else
constexpr long nr_lseek = __NR_lseek;
#endif
inline long long sys_lseek(sarg fd, long long off, sarg whence) {
#if defined(OS_LLSEEK)
    long long result = 0;
    unsigned long long u = (unsigned long long)off;
    sarg r = sys5(nr_lseek, fd, (sarg)(u >> 32), (sarg)(u & 0xffffffffu), (sarg)(uintptr_t)&result, whence);
    return r < 0 ? (long long)r : result;
#else
    return sys3(nr_lseek, fd, (sarg)off, whence);
#endif
}

/* ---------------------------------------------------------------------------
 * Kernel-ABI structs
 * ------------------------------------------------------------------------ */

/* struct __kernel_timespec, include/uapi/linux/time_types.h: 64-bit
 * seconds and nanoseconds on every arch. The time64 syscalls of 32-bit arches
 * and every 64-bit arch's plain ones take this layout. */
struct kernel_timespec {
    long long tv_sec;
    long long tv_nsec;
};
static_assert(sizeof(kernel_timespec) == 16, "kernel_timespec size");
static_assert(offsetof(kernel_timespec, tv_sec) == 0, "kernel_timespec.tv_sec");
static_assert(offsetof(kernel_timespec, tv_nsec) == 8, "kernel_timespec.tv_nsec");

/* struct __kernel_sock_timeval, include/uapi/linux/time_types.h: the 64-bit
 * timeval of SO_RCVTIMEO_NEW and SO_SNDTIMEO_NEW, and the one SO_TIMESTAMP_NEW
 * delivers. A 64-bit arch's original options take struct __kernel_old_timeval,
 * two longs: the same 16 bytes, so this struct serves the so_* options below on
 * every arch. */
struct kernel_sock_timeval {
    long long tv_sec;
    long long tv_usec;
};
static_assert(sizeof(kernel_sock_timeval) == 16, "kernel_sock_timeval size");
static_assert(offsetof(kernel_sock_timeval, tv_sec) == 0, "kernel_sock_timeval.tv_sec");
static_assert(offsetof(kernel_sock_timeval, tv_usec) == 8, "kernel_sock_timeval.tv_usec");
#if defined(__LP64__)
static_assert(sizeof(struct timeval) == sizeof(kernel_sock_timeval) &&
                  offsetof(struct timeval, tv_usec) == offsetof(kernel_sock_timeval, tv_usec),
              "64-bit: the original options' timeval is kernel_sock_timeval");
#endif

/* The kernel's sigset: _NSIG bits in unsigned longs. _NSIG is 64 on every
 * arch here (include/uapi/asm-generic/signal.h, arch/powerpc/include/uapi/
 * asm/signal.h) except mips, where it is 128 (arch/mips/include/uapi/asm/
 * signal.h). The element is the C `unsigned long`, as in the kernel's
 * sigset_t: that keeps the struct's alignment right inside kernel_sigaction
 * on 32-bit arches (4, where unsigned long long would be 8) and on x32, whose
 * rt_sigaction is the compat one with 32-bit words. rt_sigprocmask takes its
 * size. */
#if defined(__mips__)
#define OS_NSIG 128
#else
#define OS_NSIG 64
#endif
struct kernel_sigset {
    unsigned long sig[OS_NSIG / (8 * sizeof(unsigned long))];
};
static_assert(sizeof(kernel_sigset) == OS_NSIG / 8, "kernel_sigset size (_NSIG / 8)");

/* The sigsetsize argument of rt_sigprocmask, ppoll and epoll_pwait. */
constexpr size_t sigset_size = sizeof(kernel_sigset);

/* struct __kernel_itimerspec, include/uapi/linux/time_types.h: what
 * timerfd_settime64/timerfd_gettime64 (and the plain ones on 64-bit) take. */
struct kernel_itimerspec {
    kernel_timespec it_interval;
    kernel_timespec it_value;
};
static_assert(sizeof(kernel_itimerspec) == 32, "kernel_itimerspec size");

/* struct rusage as wait4 writes it: __kernel_old_timeval is two
 * __kernel_long_t, then 14 __kernel_long_t (include/uapi/linux/resource.h,
 * linux/time_types.h). __kernel_long_t is the register width (sarg): 64-bit on
 * x32 too. musl on 32-bit arches has a 64-bit time_t, so its struct rusage is
 * not this layout. */
struct kernel_rusage {
    sarg ru_utime_sec;
    sarg ru_utime_usec;
    sarg ru_stime_sec;
    sarg ru_stime_usec;
    sarg rest[14];
};
static_assert(sizeof(kernel_rusage) == 18 * sizeof(sarg), "kernel_rusage size");

/* struct rlimit64, what prlimit64 reads and writes on every arch
 * (include/uapi/linux/resource.h). */
struct kernel_rlimit64 {
    unsigned long long rlim_cur;
    unsigned long long rlim_max;
};
static_assert(sizeof(kernel_rlimit64) == 16, "kernel_rlimit64 size");

/* struct flock64, what the F_OFD_* commands take through fcntl64 on 32-bit
 * arches and fcntl on 64-bit ones (include/uapi/asm-generic/fcntl.h).
 * glibc's 32-bit struct flock has a 32-bit off_t unless _FILE_OFFSET_BITS=64. */
struct kernel_flock64 {
    short l_type;
    short l_whence;
    long long l_start;
    long long l_len;
    int l_pid;
};
static_assert(offsetof(kernel_flock64, l_start) == (alignof(long long) == 8 ? 8 : 4), "kernel_flock64.l_start");

/* siginfo_t is 128 bytes on every arch (include/uapi/asm-generic/siginfo.h
 * SI_MAX_SIZE); waitid writes the kernel's. */
static_assert(sizeof(siginfo_t) == 128, "siginfo_t size");

/* libc names that are a struct and a function at once: Kairo reaches the
 * struct through these. */
using flock_t = struct ::flock;
using sysinfo_t = struct ::sysinfo;

/* sa_handler and sa_sigaction are macros over a union member in glibc and
 * musl, so Kairo cannot name them: these set one or the other. */
using siginfo_handler = void (*)(int, siginfo_t *, void *) noexcept;
inline void sigaction_set_handler(sigaction_t *a, sighandler h) { a->sa_handler = h; }
inline void sigaction_set_sigaction(sigaction_t *a, siginfo_handler h) { a->sa_sigaction = h; }

/* SIGRTMIN/SIGRTMAX are libc calls (glibc and musl reserve the lowest
 * realtime signals for themselves), so NAME! cannot read them. */
inline int sigrtmin() { return SIGRTMIN; }
inline int sigrtmax() { return SIGRTMAX; }

/* RTLD_DEFAULT and RTLD_NEXT are pointer casts. */

/* The struct rt_sigaction reads (include/linux/signal_types.h): handler,
 * unsigned long flags, restorer where the arch defines SA_RESTORER, mask.
 * SA_RESTORER is defined on x86, arm, arm64, powerpc and s390
 * (arch/<arch>/include/uapi/asm/signal.h), not on riscv, loongarch or mips.
 * mips puts an unsigned int flags first (__ARCH_HAS_IRIX_SIGACTION; struct
 * sigaction in arch/mips/include/uapi/asm/signal.h). x32's rt_sigaction is
 * compat_sys_rt_sigaction (arch/x86/entry/syscalls/syscall_64.tbl: 512), whose
 * struct compat_sigaction has the same 32-bit words as this one compiled for
 * x32. Only described here: rt_sigaction itself stays libc's, since x86_64
 * needs libc's SA_RESTORER trampoline. */
struct kernel_sigaction {
    /* field names are not libc's: <signal.h> defines sa_handler as a macro */
#if defined(__mips__)
    unsigned int flags;
    void (*handler)(int);
    kernel_sigset mask;
#else
    void (*handler)(int);
    unsigned long flags;
#if !defined(__riscv) && !defined(__loongarch__)
#define OS_SA_RESTORER 1
    void (*restorer)(void);
#endif
    kernel_sigset mask;
#endif
};
#if defined(__mips__)
static_assert(offsetof(kernel_sigaction, handler) == sizeof(void *), "kernel_sigaction.handler (mips)");
static_assert(offsetof(kernel_sigaction, mask) == 2 * sizeof(void *), "kernel_sigaction.mask (mips)");
#else
static_assert(offsetof(kernel_sigaction, flags) == sizeof(void *), "kernel_sigaction.flags");
#if defined(OS_SA_RESTORER)
static_assert(offsetof(kernel_sigaction, mask) == 3 * sizeof(void *), "kernel_sigaction.mask");
#else
static_assert(offsetof(kernel_sigaction, mask) == 2 * sizeof(void *), "kernel_sigaction.mask (no restorer)");
#endif
#endif
static_assert(sizeof(kernel_sigaction) == offsetof(kernel_sigaction, mask) + OS_NSIG / 8, "kernel_sigaction size");

/* struct termios as TCGETS/TCSETS read it (not libc's termios, which may add
 * speed fields and a larger c_cc). Generic: four tcflag_t, c_line, then
 * c_cc[19] (include/uapi/asm-generic/termbits.h). mips: the same order with
 * NCCS 23 (arch/mips/include/uapi/asm/termbits.h). powerpc: c_cc[19] before
 * c_line, then c_ispeed and c_ospeed (arch/powerpc/include/uapi/asm/
 * termbits.h); its TCGETS is _IOR('t', 19, struct termios), so the kernel
 * copies all 44 bytes. */
#if defined(__mips__)
#define OS_NCCS 23
#else
#define OS_NCCS 19
#endif
struct kernel_termios {
    unsigned int c_iflag;
    unsigned int c_oflag;
    unsigned int c_cflag;
    unsigned int c_lflag;
#if defined(__powerpc__)
    unsigned char c_cc[OS_NCCS];
    unsigned char c_line;
    unsigned int c_ispeed;
    unsigned int c_ospeed;
#else
    unsigned char c_line;
    unsigned char c_cc[OS_NCCS];
#endif
};
static_assert(offsetof(kernel_termios, c_lflag) == 12, "kernel_termios.c_lflag");
#if defined(__powerpc__)
static_assert(offsetof(kernel_termios, c_cc) == 16, "kernel_termios.c_cc (powerpc)");
static_assert(offsetof(kernel_termios, c_line) == 35, "kernel_termios.c_line (powerpc)");
static_assert(offsetof(kernel_termios, c_ispeed) == 36, "kernel_termios.c_ispeed (powerpc)");
static_assert(sizeof(kernel_termios) == 44, "kernel_termios size (powerpc)");
#elif defined(__mips__)
static_assert(offsetof(kernel_termios, c_line) == 16, "kernel_termios.c_line (mips)");
static_assert(offsetof(kernel_termios, c_cc) == 17, "kernel_termios.c_cc (mips)");
static_assert(sizeof(kernel_termios) == 40, "kernel_termios size (mips, NCCS 23)");
#else
static_assert(sizeof(kernel_termios) == 36, "kernel_termios size (generic, NCCS 19)");
static_assert(offsetof(kernel_termios, c_line) == 16, "kernel_termios.c_line");
static_assert(offsetof(kernel_termios, c_cc) == 17, "kernel_termios.c_cc");
#endif

/* What getdents64 writes, record by record (include/linux/dirent.h). */
struct linux_dirent64 {
    unsigned long long d_ino;
    long long d_off;
    unsigned short d_reclen;
    unsigned char d_type;
    char d_name[1];
};
static_assert(offsetof(linux_dirent64, d_ino) == 0, "linux_dirent64.d_ino");
static_assert(offsetof(linux_dirent64, d_off) == 8, "linux_dirent64.d_off");
static_assert(offsetof(linux_dirent64, d_reclen) == 16, "linux_dirent64.d_reclen");
static_assert(offsetof(linux_dirent64, d_type) == 18, "linux_dirent64.d_type");
static_assert(offsetof(linux_dirent64, d_name) == 19, "linux_dirent64.d_name");

/* struct statx: libc's when it has one (musl 1.2.5, glibc 2.28 and later
 * define STATX_TYPE with it), else the kernel's 256-byte layout
 * (include/uapi/linux/stat.h and struct statx). */
#if defined(STATX_TYPE)
using statx_timestamp_t = struct ::statx_timestamp;
using statx_t = struct ::statx;
#else
struct statx_timestamp_t {
    long long tv_sec;
    unsigned int tv_nsec;
    int reserved;
};
struct statx_t {
    unsigned int stx_mask;
    unsigned int stx_blksize;
    unsigned long long stx_attributes;
    unsigned int stx_nlink;
    unsigned int stx_uid;
    unsigned int stx_gid;
    unsigned short stx_mode;
    unsigned short spare0[1];
    unsigned long long stx_ino;
    unsigned long long stx_size;
    unsigned long long stx_blocks;
    unsigned long long stx_attributes_mask;
    statx_timestamp_t stx_atime;
    statx_timestamp_t stx_btime;
    statx_timestamp_t stx_ctime;
    statx_timestamp_t stx_mtime;
    unsigned int stx_rdev_major;
    unsigned int stx_rdev_minor;
    unsigned int stx_dev_major;
    unsigned int stx_dev_minor;
    unsigned long long spare2[14];
};
#endif
static_assert(sizeof(statx_timestamp_t) == 16, "statx_timestamp size");
static_assert(sizeof(statx_t) == 256, "statx size");
static_assert(offsetof(statx_t, stx_mode) == 28, "statx.stx_mode");
static_assert(offsetof(statx_t, stx_ino) == 32, "statx.stx_ino");
static_assert(offsetof(statx_t, stx_size) == 40, "statx.stx_size");
static_assert(offsetof(statx_t, stx_atime) == 64, "statx.stx_atime");
static_assert(offsetof(statx_t, stx_mtime) == 112, "statx.stx_mtime");
static_assert(offsetof(statx_t, stx_dev_minor) == 140, "statx.stx_dev_minor");

/* libc structs the raw syscalls take as they are: pinned to the kernel's
 * layout here, so a libc that ever disagrees fails the build instead of
 * corrupting a syscall's memory. */
static_assert(sizeof(struct pollfd) == 8, "pollfd (include/uapi/asm-generic/poll.h)");
static_assert(offsetof(struct pollfd, events) == 4, "pollfd.events");
static_assert(sizeof(struct winsize) == 8, "winsize (asm-generic/termios.h)");
static_assert(sizeof(struct iovec) == 2 * sizeof(void *), "iovec (linux/uio.h)");
static_assert(sizeof(sa_family_t) == 2, "sa_family_t (linux/socket.h)");
static_assert(sizeof(struct sockaddr_in) == 16, "sockaddr_in (linux/in.h)");
static_assert(sizeof(struct sockaddr_in6) == 28, "sockaddr_in6 (linux/in6.h)");
static_assert(sizeof(struct sockaddr_un) == 110, "sockaddr_un (linux/un.h)");
static_assert(sizeof(struct sockaddr_storage) == 128, "sockaddr_storage (linux/socket.h)");
/* epoll_event is a u32 then a u64. It is packed on x86_64 and x32, to keep
 * i386's layout (include/uapi/linux/eventpoll.h, EPOLL_PACKED under
 * __x86_64__); i386 aligns a u64 to 4 anyway. Everywhere else the u64 sits at
 * 8. */
#if defined(__x86_64__) || defined(__i386__)
static_assert(sizeof(struct epoll_event) == 12, "epoll_event (x86: 12 bytes)");
static_assert(offsetof(struct epoll_event, data) == 4, "epoll_event.data (x86)");
#else
static_assert(sizeof(struct epoll_event) == 16, "epoll_event");
static_assert(offsetof(struct epoll_event, data) == 8, "epoll_event.data");
#endif
static_assert(offsetof(struct msghdr, msg_name) == 0, "msghdr.msg_name");

/* ---------------------------------------------------------------------------
 * ioctl numbers, as the kernel's unsigned int cmd. They are _IOR/_IOW
 * expansions on some arches and plain literals on others (x86 TCGETS is
 * 0x5401), so every one goes through here rather than NAME!.
 * ------------------------------------------------------------------------ */

constexpr unsigned tcgets = TCGETS;
constexpr unsigned tcsets = TCSETS;
constexpr unsigned tcsetsw = TCSETSW;

/* ---------------------------------------------------------------------------
 * Function-like macros, as functions. NAME! reads object-like macros only.
 * ------------------------------------------------------------------------ */



inline int cpu_count(const cpu_set_t *s) { return CPU_COUNT(s); }
inline void cpu_zero(cpu_set_t *s) { CPU_ZERO(s); }
inline void cpu_set(int cpu, cpu_set_t *s) { CPU_SET(cpu, s); }
inline bool cpu_isset(int cpu, const cpu_set_t *s) { return CPU_ISSET(cpu, s); }

/* epoll_data's u32 and u64 members are named like Kairo's integer types.
 * Kairo spells them `ev.data.#u64`, but a `.#name` member access of a C
 * struct reaches the backend as `__x23name`, no such member, so these stand
 * in for the escape. Pointers, not references: epoll_event is packed on
 * x86_64. */
inline uint32_t epoll_data_u32(const struct epoll_event *e) { return e->data.u32; }
inline uint64_t epoll_data_u64(const struct epoll_event *e) { return e->data.u64; }
inline void epoll_set_data_u32(struct epoll_event *e, uint32_t v) { e->data.u32 = v; }
inline void epoll_set_data_u64(struct epoll_event *e, uint64_t v) { e->data.u64 = v; }

/* ---------------------------------------------------------------------------
 * Kernel constants no libc header defines (FUTEX_*), or that an older libc
 * lacks (glibc 2.31 has no CLOSE_RANGE_*, GRND_INSECURE or P_PIDFD). The values
 * are kernel ABI and fixed; where a libc does define one, it must agree.
 * ------------------------------------------------------------------------ */

/* include/uapi/linux/futex.h */
constexpr int futex_wait = 0;
constexpr int futex_wake = 1;
constexpr int futex_wait_bitset = 9;
constexpr int futex_wake_bitset = 10;
constexpr int futex_private_flag = 128;
constexpr int futex_clock_realtime = 256;
constexpr int futex_wait_private = futex_wait | futex_private_flag;
constexpr int futex_wake_private = futex_wake | futex_private_flag;
constexpr int futex_wait_bitset_private = futex_wait_bitset | futex_private_flag;
constexpr int futex_wake_bitset_private = futex_wake_bitset | futex_private_flag;
constexpr unsigned futex_bitset_match_any = 0xffffffffu;

/* include/uapi/linux/close_range.h */
constexpr unsigned close_range_unshare = 1u << 1;
constexpr unsigned close_range_cloexec = 1u << 2;
#if defined(CLOSE_RANGE_CLOEXEC)
static_assert(CLOSE_RANGE_CLOEXEC == close_range_cloexec, "libc CLOSE_RANGE_CLOEXEC");
#endif

/* include/uapi/linux/wait.h (glibc declares P_* as an enum) */
constexpr int p_all = 0;
constexpr int p_pid = 1;
constexpr int p_pgid = 2;
constexpr int p_pidfd = 3;
static_assert(P_PID == p_pid && P_ALL == p_all, "libc P_*");

/* include/uapi/linux/random.h */
constexpr unsigned grnd_nonblock = 0x1;
constexpr unsigned grnd_random = 0x2;
constexpr unsigned grnd_insecure = 0x4;
static_assert(GRND_NONBLOCK == grnd_nonblock && GRND_RANDOM == grnd_random, "libc GRND_*");

/* Socket timeouts and timestamps: include/uapi/asm-generic/socket.h, with the
 * original timeout numbers of arch/mips/include/uapi/asm/socket.h (0x1006,
 * 0x1005) and arch/powerpc/include/uapi/asm/socket.h (18, 19). Each takes or
 * delivers a kernel_sock_timeval (SO_TIMESTAMPING: kernel_timespec[3]).
 * A 64-bit arch (x32 included: its kernel long is 64-bit) keeps the original
 * options, already 64-bit and there since before 4.19. A 32-bit arch uses the
 * _NEW ones, the only ones with a 64-bit time there; they need Linux 5.1, the
 * 32-bit floor. libc's SO_RCVTIMEO is no use: 32-bit glibc picks by its own
 * 32-bit time_t, behind a sizeof test NAME! cannot read. */
#if defined(__LP64__) || defined(__x86_64__)
#if defined(__mips__)
constexpr int so_rcvtimeo = 0x1006;
constexpr int so_sndtimeo = 0x1005;
#elif defined(__powerpc__)
constexpr int so_rcvtimeo = 18;
constexpr int so_sndtimeo = 19;
#else
constexpr int so_rcvtimeo = 20;
constexpr int so_sndtimeo = 21;
#endif
constexpr int so_timestamp = 29;
constexpr int so_timestampns = 35;
constexpr int so_timestamping = 37;
#else
constexpr int so_timestamp = 63;
constexpr int so_timestampns = 64;
constexpr int so_timestamping = 65;
constexpr int so_rcvtimeo = 66;
constexpr int so_sndtimeo = 67;
#endif
/* A libc with a 64-bit time_t picks the same options. */
static_assert(sizeof(time_t) != 8 || (SO_RCVTIMEO == so_rcvtimeo && SO_SNDTIMEO == so_sndtimeo &&
                                      SO_TIMESTAMP == so_timestamp && SO_TIMESTAMPNS == so_timestampns &&
                                      SO_TIMESTAMPING == so_timestamping),
              "libc SO_RCVTIMEO/SO_SNDTIMEO/SO_TIMESTAMP*");
#if !defined(__LP64__) && !defined(__x86_64__) && defined(SO_RCVTIMEO_NEW)
static_assert(SO_RCVTIMEO_NEW == so_rcvtimeo && SO_SNDTIMEO_NEW == so_sndtimeo &&
                  SO_TIMESTAMP_NEW == so_timestamp && SO_TIMESTAMPNS_NEW == so_timestampns &&
                  SO_TIMESTAMPING_NEW == so_timestamping,
              "libc SO_*_NEW");
#endif

/* include/uapi/linux/fs.h */
constexpr unsigned rename_noreplace = 1u << 0;
constexpr unsigned rename_exchange = 1u << 1;
constexpr unsigned rename_whiteout = 1u << 2;
#if defined(RENAME_NOREPLACE)
static_assert(RENAME_NOREPLACE == rename_noreplace, "libc RENAME_NOREPLACE");
#endif

/* include/uapi/linux/stat.h */
constexpr unsigned statx_type = 0x1u;
constexpr unsigned statx_mode = 0x2u;
constexpr unsigned statx_nlink = 0x4u;
constexpr unsigned statx_uid = 0x8u;
constexpr unsigned statx_gid = 0x10u;
constexpr unsigned statx_atime = 0x20u;
constexpr unsigned statx_mtime = 0x40u;
constexpr unsigned statx_ctime = 0x80u;
constexpr unsigned statx_ino = 0x100u;
constexpr unsigned statx_size = 0x200u;
constexpr unsigned statx_blocks = 0x400u;
constexpr unsigned statx_basic_stats = 0x7ffu;
constexpr unsigned statx_btime = 0x800u;
constexpr unsigned statx_mnt_id = 0x1000u;
#if defined(STATX_BASIC_STATS)
static_assert(STATX_BASIC_STATS == statx_basic_stats, "libc STATX_BASIC_STATS");
#endif

/* include/uapi/linux/fcntl.h */
constexpr int at_no_automount = 0x800;
constexpr int at_empty_path = 0x1000;
constexpr int at_statx_sync_as_stat = 0x0000;
constexpr int at_statx_force_sync = 0x2000;
constexpr int at_statx_dont_sync = 0x4000;
#if defined(AT_EMPTY_PATH)
static_assert(AT_EMPTY_PATH == at_empty_path, "libc AT_EMPTY_PATH");
#endif

/* include/uapi/linux/fs.h: FICLONE is _IOW(0x94, 9, int), which differs
 * per arch through _IOW's direction bits (mips, powerpc, sparc). */
constexpr unsigned ficlone = _IOW(0x94, 9, int);

/* libc's clone, which switches the child onto `stack` and calls fn(arg)
 * there (the stack switch clone3 would need written per arch in assembly).
 * The flags are the ones posix_spawn uses (CLONE_VM | CLONE_VFORK, so the
 * caller sleeps until the child execs or exits) plus CLONE_PIDFD
 * (include/uapi/linux/sched.h, 0x1000; Linux 5.2): the kernel stores a
 * pidfd at `pidfd`. A kernel before 5.2 ignores the bit and leaves *pidfd
 * as it was. `stack` is the top of the child's stack. */
using clone_fn = int (*)(void *) noexcept;
constexpr int clone_pidfd = 0x00001000;
#if defined(CLONE_PIDFD)
static_assert(CLONE_PIDFD == clone_pidfd, "libc CLONE_PIDFD");
#endif
inline int clone_vfork(clone_fn fn, void *stack, void *arg, int *pidfd) {
    return ::clone(reinterpret_cast<int (*)(void *)>(fn), stack, CLONE_VM | CLONE_VFORK | clone_pidfd | SIGCHLD, arg,
                   pidfd);
}

/* si_pid and si_status are macros over union members in glibc. */
inline int siginfo_pid(const siginfo_t *i) { return i->si_pid; }
inline int siginfo_status(const siginfo_t *i) { return i->si_status; }
inline int siginfo_code(const siginfo_t *i) { return i->si_code; }

/* include/uapi/linux/pidfd.h (O_NONBLOCK is per-arch, so this reads
 * libc's) */
constexpr int pidfd_nonblock = O_NONBLOCK;

/* What getauxval and the auxv know as AT_PAGESZ and AT_HWCAP; glibc and
 * musl both define them in <sys/auxv.h> via <elf.h>. */
constexpr unsigned long at_pagesz = AT_PAGESZ;
constexpr unsigned long at_hwcap = AT_HWCAP;

/* getauxval's key and value are unsigned long, which is size_t's width on
 * every Linux ABI (x32 too). Kairo sees size_t as usize but unsigned long as
 * u32 or u64 by arch, so a direct call from usize does not convert on a 32-bit
 * arch; the size_t signature here is the same call on every arch. */
static_assert(sizeof(unsigned long) == sizeof(size_t), "auxv word is size_t");
inline size_t auxval(size_t kind) { return getauxval(kind); }

/* ---------------------------------------------------------------------------
 * io_uring, include/uapi/linux/io_uring.h
 *
 * The oldest libc roots have no <linux/io_uring.h>, so the layouts are
 * written here. An sqe's unions are flattened to the member a read, write,
 * poll, cancel or timeout request uses: `off`, `addr`, `op_flags`.
 * ------------------------------------------------------------------------ */

struct io_uring_sqe {
    unsigned char opcode;
    unsigned char flags;
    unsigned short ioprio;
    int fd;
    unsigned long long off;
    unsigned long long addr;
    unsigned len;
    unsigned op_flags;
    unsigned long long user_data;
    unsigned short buf_index;
    unsigned short personality;
    int splice_fd_in;
    unsigned long long addr3;
    unsigned long long pad2;
};
static_assert(sizeof(io_uring_sqe) == 64, "io_uring_sqe size");
static_assert(offsetof(io_uring_sqe, user_data) == 32, "io_uring_sqe.user_data");

struct io_uring_cqe {
    unsigned long long user_data;
    int res;
    unsigned flags;
};
static_assert(sizeof(io_uring_cqe) == 16, "io_uring_cqe size");

struct io_sqring_offsets {
    unsigned head;
    unsigned tail;
    unsigned ring_mask;
    unsigned ring_entries;
    unsigned flags;
    unsigned dropped;
    unsigned array;
    unsigned resv1;
    unsigned long long user_addr;
};

struct io_cqring_offsets {
    unsigned head;
    unsigned tail;
    unsigned ring_mask;
    unsigned ring_entries;
    unsigned overflow;
    unsigned cqes;
    unsigned flags;
    unsigned resv1;
    unsigned long long user_addr;
};

struct io_uring_params {
    unsigned sq_entries;
    unsigned cq_entries;
    unsigned flags;
    unsigned sq_thread_cpu;
    unsigned sq_thread_idle;
    unsigned features;
    unsigned wq_fd;
    unsigned resv[3];
    io_sqring_offsets sq_off;
    io_cqring_offsets cq_off;
};
static_assert(sizeof(io_uring_params) == 120, "io_uring_params size");
static_assert(offsetof(io_uring_params, cq_off) == 80, "io_uring_params.cq_off");

/* io_uring_enter's argument under IORING_ENTER_EXT_ARG; `ts` is the address
 * of a kernel_timespec, or 0. */
struct io_uring_getevents_arg {
    unsigned long long sigmask;
    unsigned sigmask_sz;
    unsigned min_wait_usec;
    unsigned long long ts;
};
static_assert(sizeof(io_uring_getevents_arg) == 24, "io_uring_getevents_arg size");

constexpr unsigned char ioring_op_poll_add = 6;
constexpr unsigned char ioring_op_accept = 13;
constexpr unsigned char ioring_op_async_cancel = 14;
constexpr unsigned char ioring_op_connect = 16;
constexpr unsigned char ioring_op_read = 22;
constexpr unsigned char ioring_op_write = 23;
constexpr unsigned char ioring_op_send = 26;
constexpr unsigned char ioring_op_recv = 27;
constexpr unsigned ioring_enter_getevents = 1u << 0;
constexpr unsigned ioring_enter_ext_arg = 1u << 3;
constexpr unsigned ioring_feat_single_mmap = 1u << 0;
constexpr unsigned ioring_feat_nodrop = 1u << 1;
constexpr unsigned ioring_feat_rw_cur_pos = 1u << 3;
constexpr unsigned ioring_feat_fast_poll = 1u << 5;
constexpr unsigned ioring_feat_ext_arg = 1u << 8;
constexpr long long ioring_off_sq_ring = 0;
constexpr long long ioring_off_sqes = 0x10000000;

/* inotify (include/uapi/linux/inotify.h). One record of a read: this head,
 * then `len` bytes of name padded with zero bytes, so records follow each
 * other at 16 + len. */
struct inotify_event_head {
    int wd;
    unsigned mask;
    unsigned cookie;
    unsigned len;
};
static_assert(sizeof(inotify_event_head) == 16, "inotify_event_head size");

constexpr unsigned in_access = 0x00000001;
constexpr unsigned in_modify = 0x00000002;
constexpr unsigned in_attrib = 0x00000004;
constexpr unsigned in_close_write = 0x00000008;
constexpr unsigned in_close_nowrite = 0x00000010;
constexpr unsigned in_open = 0x00000020;
constexpr unsigned in_moved_from = 0x00000040;
constexpr unsigned in_moved_to = 0x00000080;
constexpr unsigned in_create = 0x00000100;
constexpr unsigned in_delete = 0x00000200;
constexpr unsigned in_delete_self = 0x00000400;
constexpr unsigned in_move_self = 0x00000800;
constexpr unsigned in_unmount = 0x00002000;
constexpr unsigned in_q_overflow = 0x00004000;
constexpr unsigned in_ignored = 0x00008000;
constexpr unsigned in_onlydir = 0x01000000;
constexpr unsigned in_dont_follow = 0x02000000;
constexpr unsigned in_excl_unlink = 0x04000000;
constexpr unsigned in_mask_create = 0x10000000;
constexpr unsigned in_mask_add = 0x20000000;
constexpr unsigned in_isdir = 0x40000000;
constexpr unsigned in_oneshot = 0x80000000;
/* inotify_init1's flags are the open flags of the arch (alpha, mips, parisc
 * and sparc differ). */
constexpr int in_nonblock = O_NONBLOCK;
constexpr int in_cloexec = O_CLOEXEC;

/* Named through os for the reason posix.hh does (musl's bits/alltypes.h). */
using pthread_key_t = ::pthread_key_t;

} // namespace os

#include "linux_layout.hh"

#endif /* __linux__ */
