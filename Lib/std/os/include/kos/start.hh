/* --- The Kairo Project ------------------- Lib/std/os/include/kos/start.hh --- *
 *
 *   A process entry for a Linux program that talks to the kernel only
 *   through the raw syscall primitive (kos::sys0..sys6 in linux.hh) and
 *   links no C runtime and no C library. Import it from the program's own
 *   file and build with the entry named:
 *
 *       ffi "c++" import "kos/start.hh" as c        // also brings linux.hh
 *       kairo prog.k --target=<arch>-linux-musl --freestanding \
 *             --entry=_start --ffi-include=<std dir>/os/include
 *
 *   linux.hh needs the target's C headers, though no C library is linked.
 *   --freestanding finds a sysroot shipped with the toolchain but not one
 *   built on first use: for such a target add --sysroot=<root>, the path
 *   `ksys ensure <target>` prints.
 *
 *   _start reads argc, argv and envp off the initial stack, keeps them in
 *   kos::start_argc, kos::start_argv and kos::start_envp, calls the
 *   program's `fn main` as C main(argc, argv, envp), and passes main's
 *   result to exit_group. It never returns. A `fn main()` without
 *   parameters reads the three from kos::start_*.
 *
 *   No library runs before main or links after it. std, builtin and the
 *   Kairo runtime are not available (--freestanding cannot import std).
 *   Nothing sets up a thread pointer, so thread globals and the stack
 *   protector do not work. Nothing applies relocations, so the program must
 *   link as a static non-PIE executable: a musl target does by default,
 *   elsewhere add --static -fno-pie. The compiler may still emit calls to
 *   memcpy, memmove, memset and memcmp (an array initializer can become
 *   one), and with optimization strlen for a loop that finds a string's
 *   end; a program that triggers them defines them itself.
 *
 *   _start is weak: a link that also brings a C runtime's crt1 keeps that
 *   _start and this one is dropped. Nothing in std includes this header.
 *
 *   Each arch block cites what it follows: the arch's psABI for the initial
 *   stack and the outermost frame, the kernel's start_thread for the
 *   registers at entry (Linux source tree paths), and musl's crt_arch.h for
 *   the same entry written for a C runtime (paths in the musl tree).
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if !defined(__linux__)
#error "kos/start.hh: Linux only"
#endif

#include "linux.hh"

#include <stdint.h>

namespace kos {
inline int start_argc;
inline char **start_argv;
inline char **start_envp;
} // namespace kos

/* C++ may not name ::main, so main is reached under another name bound to
 * the same symbol. Kairo's `fn main` is C main; one without parameters
 * ignores the three arguments, which every Linux calling convention allows
 * (the caller owns the argument area). */
extern "C" int kos_start_main(int, char **, char **) __asm__("main");

/* sp is the stack pointer the kernel entered _start with. Every slot of the
 * initial stack is one elf_addr_t, pointer sized (u32 on x32 and the other
 * compat ABIs): argc, argv[0..argc-1], 0, envp[...], 0, auxv
 * (fs/binfmt_elf.c create_elf_tables). */
extern "C" [[noreturn]] inline __attribute__((used)) void kos_start_c(uintptr_t *sp) {
    int argc = (int)sp[0];
    char **argv = (char **)(sp + 1);
    char **envp = argv + argc + 1;
    kos::start_argc = argc;
    kos::start_argv = argv;
    kos::start_envp = envp;
    int status = kos_start_main(argc, argv, envp);
    for (;;)
        kos::sys1(__NR_exit_group, status);
}

#define KOS_START_HEAD(fn_type) \
    ".pushsection .text\n.weak _start\n.type _start," fn_type "\n.balign 4\n"
#define KOS_START_TAIL ".size _start, .-_start\n.popsection\n"

#if defined(__x86_64__)
/* SysV AMD64 psABI 3.4.1 (Initial Stack and Register State): rsp at argc
 * and 16-byte aligned, rbp zeroed by user code to mark the deepest frame.
 * arch/x86/kernel/process_64.c start_thread_common; musl
 * arch/x86_64/crt_arch.h, arch/x32/crt_arch.h. On x32 the slots are 32
 * bits and only the low half of rsp is an address. rsp is 16-byte aligned
 * at the call, so the callee sees rsp+8 on a 16-byte boundary. */
#if defined(__ILP32__)
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\txor %ebp, %ebp\n"
        "\tmov %esp, %edi\n"
        "\tand $-16, %esp\n"
        "\tcall kos_start_c\n"
        "\tud2\n"
        KOS_START_TAIL);
#else
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\txor %ebp, %ebp\n"
        "\tmov %rsp, %rdi\n"
        "\tand $-16, %rsp\n"
        "\tcall kos_start_c\n"
        "\tud2\n"
        KOS_START_TAIL);
#endif

#elif defined(__i386__)
/* i386 SysV psABI (Process Initialization; the 16-byte stack alignment of
 * the Linux i386 psABI 1.1): esp at argc, ebp zeroed for the outermost
 * frame, the argument on the stack. arch/x86/kernel/process_32.c
 * start_thread; musl arch/i386/crt_arch.h. 12 bytes of padding plus the
 * pushed sp leave esp on a 16-byte boundary at the call. */
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\txor %ebp, %ebp\n"
        "\tmov %esp, %eax\n"
        "\tand $-16, %esp\n"
        "\tsub $12, %esp\n"
        "\tpush %eax\n"
        "\tcall kos_start_c\n"
        "\tud2\n"
        KOS_START_TAIL);

#elif defined(__aarch64__)
/* AAPCS64 6.2.3 (the frame record chain ends at a zero frame pointer) and
 * 6.4.5.1 (sp 16-byte aligned); x29 and x30 zeroed so an unwinder stops
 * here. arch/arm64/include/asm/processor.h start_thread; musl
 * arch/aarch64/crt_arch.h. Same code for aarch64_be: only data order
 * differs. */
__asm__(KOS_START_HEAD("%function")
        "_start:\n"
        "\tmov x29, #0\n"
        "\tmov x30, #0\n"
        "\tmov x0, sp\n"
        "\tand sp, x0, #-16\n"
        "\tbl kos_start_c\n"
        "\tbrk #0\n"
        KOS_START_TAIL);

#elif defined(__arm__)
/* AAPCS 6.2.1.2 (sp 8-byte aligned at a public interface; 16 here) with fp
 * and lr zeroed for the outermost frame. The kernel enters in Thumb state
 * when the entry address has bit 0 set (arch/arm/include/asm/processor.h
 * start_thread), so on a Thumb target _start is marked a Thumb function
 * and the linker sets that bit in e_entry. Thumb-2 cannot AND into sp, so
 * the aligned value goes through ip, as in musl arch/arm/crt_arch.h. The
 * trap after the call is the permanently undefined encoding: ARMv6 has no
 * `udf` mnemonic. */
#if defined(__thumb__)
#if !defined(__thumb2__)
#error "kos/start.hh: Thumb-1 (no Thumb-2) is not supported; build the entry for ARM state"
#endif
#define KOS_START_ARM_MODE ".syntax unified\n.thumb\n.thumb_func\n"
#define KOS_START_ARM_TRAP "\t.inst.n 0xde00\n"
#else
#define KOS_START_ARM_MODE ".syntax unified\n.arm\n"
#define KOS_START_ARM_TRAP "\t.inst 0xe7f000f0\n"
#endif
__asm__(KOS_START_HEAD("%function") KOS_START_ARM_MODE
        "_start:\n"
        "\tmov fp, #0\n"
        "\tmov lr, #0\n"
        "\tmov r0, sp\n"
        "\tbic ip, r0, #15\n"
        "\tmov sp, ip\n"
        "\tbl kos_start_c\n"
        KOS_START_ARM_TRAP
        KOS_START_TAIL);
#undef KOS_START_ARM_MODE
#undef KOS_START_ARM_TRAP

#elif defined(__riscv)
/* RISC-V ELF psABI (sp 16-byte aligned; gp holds __global_pointer$, which
 * the startup code loads and the linker may relax against); fp (s0) and
 * ra zeroed for the outermost frame. arch/riscv/kernel/process.c
 * start_thread; musl arch/riscv64/crt_arch.h, arch/riscv32/crt_arch.h.
 * gp is loaded with relaxation off, or the load would be relaxed against
 * the gp it sets. */
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        ".weak __global_pointer$\n"
        ".hidden __global_pointer$\n"
        ".option push\n"
        ".option norelax\n"
        "\tlla gp, __global_pointer$\n"
        ".option pop\n"
        "\tli s0, 0\n"
        "\tli ra, 0\n"
        "\tmv a0, sp\n"
        "\tandi sp, sp, -16\n"
        "\tcall kos_start_c\n"
        "\tunimp\n"
        KOS_START_TAIL);

#elif defined(__loongarch__) && __loongarch_grlen == 64
/* LoongArch ELF psABI (sp 16-byte aligned); fp and ra zeroed for the
 * outermost frame. arch/loongarch/kernel/process.c start_thread; musl
 * arch/loongarch64/crt_arch.h. bstrins.d clears the low four bits of sp. */
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\tmove $fp, $zero\n"
        "\tmove $ra, $zero\n"
        "\tmove $a0, $sp\n"
        "\tbstrins.d $sp, $zero, 3, 0\n"
        "\tbl kos_start_c\n"
        "\tbreak 0\n"
        KOS_START_TAIL);

#elif defined(__powerpc64__)
/* ELFv2 ABI (OpenPOWER 64-bit ELF V2 ABI Specification 2.2.1, 2.3.2):
 * a global entry point receives its own address in r12 and derives the TOC
 * pointer (r2) from it; the kernel sets r12 to e_entry for an ELFv2 program
 * (arch/powerpc/kernel/process.c start_thread). The stack is 16-byte
 * aligned and the outermost frame is a 32-byte minimum frame whose back
 * chain and saved LR are zero. musl arch/powerpc64/crt_arch.h. ELFv1 enters
 * through a function descriptor and is not handled. */
#if !defined(_CALL_ELF) || _CALL_ELF != 2
#error "kos/start.hh: powerpc64 ELFv1 is not supported"
#endif
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\taddis 2, 12, .TOC.-_start@ha\n"
        "\taddi 2, 2, .TOC.-_start@l\n"
        "\tmr 3, 1\n"
        "\tclrrdi 1, 1, 4\n"
        "\tli 0, 0\n"
        "\tstdu 0, -32(1)\n"
        "\tmtlr 0\n"
        "\tbl kos_start_c\n"
        "\tnop\n"
        "\ttrap\n"
        KOS_START_TAIL);

#elif defined(__powerpc__)
/* Power Architecture 32-bit ABI Supplement (Process Initialization; the
 * stack frame): r1 16-byte aligned, the outermost frame's back chain word
 * and LR zero. arch/powerpc/kernel/process.c start_thread; musl
 * arch/powerpc/crt_arch.h. stwu leaves the old r1 as the back chain, which
 * the stw then clears. */
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\tmr 3, 1\n"
        "\tclrrwi 1, 1, 4\n"
        "\tli 0, 0\n"
        "\tstwu 1, -16(1)\n"
        "\tmtlr 0\n"
        "\tstw 0, 0(1)\n"
        "\tbl kos_start_c\n"
        "\ttrap\n"
        KOS_START_TAIL);

#elif defined(__s390x__)
/* s390x ELF ABI Supplement (Process Initialization; Stack Frame): a caller
 * provides a 160-byte register save area below its sp, and the outermost
 * frame's back chain word (0(%r15)) is zero. arch/s390/include/asm/
 * processor.h start_thread; musl arch/s390x/crt_arch.h. The stack is
 * rounded down to 16 bytes before the frame (the ABI asks for 8). The
 * trap is opcode 0, which is not an instruction. */
__asm__(KOS_START_HEAD("@function")
        "_start:\n"
        "\tlgr %r2, %r15\n"
        "\tnill %r15, 0xfff0\n"
        "\taghi %r15, -160\n"
        "\tlghi %r0, 0\n"
        "\tstg %r0, 0(%r15)\n"
        "\tbrasl %r14, kos_start_c\n"
        "\t.short 0\n"
        KOS_START_TAIL);

#elif defined(__mips__) && (_MIPS_SIM == _ABIO32 || _MIPS_SIM == _ABI64)
/* SysV MIPS psABI (Process Initialization: $sp at argc) and, for n64, the
 * MIPSpro N32/64 ABI Handbook. Under abicalls a function may compute $gp
 * from its own address in $t9 ($25), so the callee's address goes in $t9
 * and the call is jalr $t9. o32 makes the caller reserve 16 bytes for the
 * four argument registers; n64 has no such area. $sp is 16-byte aligned
 * (o32 asks for 8) and $fp zeroed for the outermost frame.
 * arch/mips/kernel/process.c start_thread; musl arch/mips/crt_arch.h,
 * arch/mips64/crt_arch.h. The address is built from absolute halves: a
 * static non-PIE link resolves them, any other link refuses them. */
#if _MIPS_SIM == _ABIO32
#define KOS_START_MIPS_CALL                     \
    "\tlui $25, %hi(kos_start_c)\n"             \
    "\taddiu $25, $25, %lo(kos_start_c)\n"      \
    "\tmove $4, $sp\n"                          \
    "\tli $8, -16\n"                            \
    "\tand $sp, $sp, $8\n"                      \
    "\taddiu $sp, $sp, -16\n"
#else
#define KOS_START_MIPS_CALL                     \
    "\tlui $25, %highest(kos_start_c)\n"        \
    "\tdaddiu $25, $25, %higher(kos_start_c)\n" \
    "\tdsll $25, $25, 16\n"                     \
    "\tdaddiu $25, $25, %hi(kos_start_c)\n"     \
    "\tdsll $25, $25, 16\n"                     \
    "\tdaddiu $25, $25, %lo(kos_start_c)\n"     \
    "\tmove $4, $sp\n"                          \
    "\tdaddiu $8, $0, -16\n"                    \
    "\tand $sp, $sp, $8\n"
#endif
__asm__(KOS_START_HEAD("@function")
        ".set push\n"
        ".set reorder\n"
        "_start:\n"
        "\tmove $fp, $0\n"
        KOS_START_MIPS_CALL
        "\tjalr $25\n"
        "\tbreak\n"
        ".set pop\n"
        KOS_START_TAIL);
#undef KOS_START_MIPS_CALL

#else
#error "kos/start.hh: no _start for this Linux arch"
#endif

#undef KOS_START_HEAD
#undef KOS_START_TAIL
