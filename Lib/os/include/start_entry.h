/* --- The Kairo Project ---------------- Lib/os/include/start_entry.h --- *
 *
 *   The process entry of a Linux program with no C runtime, per arch, as
 *   assembly: it takes the stack pointer the kernel entered with, sets up
 *   the outermost frame the psABI asks for, and calls a C function with it
 *   as the only argument, which never returns. Shared by start.hh (_start,
 *   os_start_c) and free_start.c (os_free_start, os_free_start_c), each of
 *   which names the two before including it:
 *
 *       #define OS_START_SYM "_start"       the entry, a weak symbol
 *       #define OS_START_FN  "os_start_c"   void (uintptr_t *sp), noreturn
 *
 *   Plain C: the file holds only top-level assembly.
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

#if !defined(__linux__)
#error "start_entry.h: Linux only"
#endif

#if !defined(OS_START_SYM) || !defined(OS_START_FN)
#error "start_entry.h: define OS_START_SYM and OS_START_FN first"
#endif

#define OS_START_HEAD(fn_type) \
    ".pushsection .text\n.weak " OS_START_SYM "\n.type " OS_START_SYM "," fn_type "\n.balign 4\n"
#define OS_START_TAIL ".size " OS_START_SYM ", .-" OS_START_SYM "\n.popsection\n"

#if defined(__x86_64__)
/* SysV AMD64 psABI 3.4.1 (Initial Stack and Register State): rsp at argc
 * and 16-byte aligned, rbp zeroed by user code to mark the deepest frame.
 * arch/x86/kernel/process_64.c start_thread_common; musl
 * arch/x86_64/crt_arch.h, arch/x32/crt_arch.h. On x32 the slots are 32
 * bits and only the low half of rsp is an address. rsp is 16-byte aligned
 * at the call, so the callee sees rsp+8 on a 16-byte boundary. */
#if defined(__ILP32__)
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\txor %ebp, %ebp\n"
        "\tmov %esp, %edi\n"
        "\tand $-16, %esp\n"
        "\tcall " OS_START_FN "\n"
        "\tud2\n"
        OS_START_TAIL);
#else
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\txor %ebp, %ebp\n"
        "\tmov %rsp, %rdi\n"
        "\tand $-16, %rsp\n"
        "\tcall " OS_START_FN "\n"
        "\tud2\n"
        OS_START_TAIL);
#endif

#elif defined(__i386__)
/* i386 SysV psABI (Process Initialization; the 16-byte stack alignment of
 * the Linux i386 psABI 1.1): esp at argc, ebp zeroed for the outermost
 * frame, the argument on the stack. arch/x86/kernel/process_32.c
 * start_thread; musl arch/i386/crt_arch.h. 12 bytes of padding plus the
 * pushed sp leave esp on a 16-byte boundary at the call. */
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\txor %ebp, %ebp\n"
        "\tmov %esp, %eax\n"
        "\tand $-16, %esp\n"
        "\tsub $12, %esp\n"
        "\tpush %eax\n"
        "\tcall " OS_START_FN "\n"
        "\tud2\n"
        OS_START_TAIL);

#elif defined(__aarch64__)
/* AAPCS64 6.2.3 (the frame record chain ends at a zero frame pointer) and
 * 6.4.5.1 (sp 16-byte aligned); x29 and x30 zeroed so an unwinder stops
 * here. arch/arm64/include/asm/processor.h start_thread; musl
 * arch/aarch64/crt_arch.h. Same code for aarch64_be: only data order
 * differs. */
__asm__(OS_START_HEAD("%function")
        OS_START_SYM ":\n"
        "\tmov x29, #0\n"
        "\tmov x30, #0\n"
        "\tmov x0, sp\n"
        "\tand sp, x0, #-16\n"
        "\tbl " OS_START_FN "\n"
        "\tbrk #0\n"
        OS_START_TAIL);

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
#error "start_entry.h: Thumb-1 (no Thumb-2) is not supported; build the entry for ARM state"
#endif
#define OS_START_ARM_MODE ".syntax unified\n.thumb\n.thumb_func\n"
#define OS_START_ARM_TRAP "\t.inst.n 0xde00\n"
#else
#define OS_START_ARM_MODE ".syntax unified\n.arm\n"
#define OS_START_ARM_TRAP "\t.inst 0xe7f000f0\n"
#endif
__asm__(OS_START_HEAD("%function") OS_START_ARM_MODE
        OS_START_SYM ":\n"
        "\tmov fp, #0\n"
        "\tmov lr, #0\n"
        "\tmov r0, sp\n"
        "\tbic ip, r0, #15\n"
        "\tmov sp, ip\n"
        "\tbl " OS_START_FN "\n"
        OS_START_ARM_TRAP
        OS_START_TAIL);
#undef OS_START_ARM_MODE
#undef OS_START_ARM_TRAP

#elif defined(__riscv)
/* RISC-V ELF psABI (sp 16-byte aligned; gp holds __global_pointer$, which
 * the startup code loads and the linker may relax against); fp (s0) and
 * ra zeroed for the outermost frame. arch/riscv/kernel/process.c
 * start_thread; musl arch/riscv64/crt_arch.h, arch/riscv32/crt_arch.h.
 * gp is loaded with relaxation off, or the load would be relaxed against
 * the gp it sets. */
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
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
        "\tcall " OS_START_FN "\n"
        "\tunimp\n"
        OS_START_TAIL);

#elif defined(__loongarch__) && __loongarch_grlen == 64
/* LoongArch ELF psABI (sp 16-byte aligned); fp and ra zeroed for the
 * outermost frame. arch/loongarch/kernel/process.c start_thread; musl
 * arch/loongarch64/crt_arch.h. bstrins.d clears the low four bits of sp. */
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\tmove $fp, $zero\n"
        "\tmove $ra, $zero\n"
        "\tmove $a0, $sp\n"
        "\tbstrins.d $sp, $zero, 3, 0\n"
        "\tbl " OS_START_FN "\n"
        "\tbreak 0\n"
        OS_START_TAIL);

#elif defined(__powerpc64__)
/* ELFv2 ABI (OpenPOWER 64-bit ELF V2 ABI Specification 2.2.1, 2.3.2):
 * a global entry point receives its own address in r12 and derives the TOC
 * pointer (r2) from it; the kernel sets r12 to e_entry for an ELFv2 program
 * (arch/powerpc/kernel/process.c start_thread). The stack is 16-byte
 * aligned and the outermost frame is a 32-byte minimum frame whose back
 * chain and saved LR are zero. musl arch/powerpc64/crt_arch.h. ELFv1 enters
 * through a function descriptor and is not handled. */
#if !defined(_CALL_ELF) || _CALL_ELF != 2
#error "start_entry.h: powerpc64 ELFv1 is not supported"
#endif
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\taddis 2, 12, .TOC.-" OS_START_SYM "@ha\n"
        "\taddi 2, 2, .TOC.-" OS_START_SYM "@l\n"
        "\tmr 3, 1\n"
        "\tclrrdi 1, 1, 4\n"
        "\tli 0, 0\n"
        "\tstdu 0, -32(1)\n"
        "\tmtlr 0\n"
        "\tbl " OS_START_FN "\n"
        "\tnop\n"
        "\ttrap\n"
        OS_START_TAIL);

#elif defined(__powerpc__)
/* Power Architecture 32-bit ABI Supplement (Process Initialization; the
 * stack frame): r1 16-byte aligned, the outermost frame's back chain word
 * and LR zero. arch/powerpc/kernel/process.c start_thread; musl
 * arch/powerpc/crt_arch.h. stwu leaves the old r1 as the back chain, which
 * the stw then clears. */
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\tmr 3, 1\n"
        "\tclrrwi 1, 1, 4\n"
        "\tli 0, 0\n"
        "\tstwu 1, -16(1)\n"
        "\tmtlr 0\n"
        "\tstw 0, 0(1)\n"
        "\tbl " OS_START_FN "\n"
        "\ttrap\n"
        OS_START_TAIL);

#elif defined(__s390x__)
/* s390x ELF ABI Supplement (Process Initialization; Stack Frame): a caller
 * provides a 160-byte register save area below its sp, and the outermost
 * frame's back chain word (0(%r15)) is zero. arch/s390/include/asm/
 * processor.h start_thread; musl arch/s390x/crt_arch.h. The stack is
 * rounded down to 16 bytes before the frame (the ABI asks for 8). The
 * trap is opcode 0, which is not an instruction. */
__asm__(OS_START_HEAD("@function")
        OS_START_SYM ":\n"
        "\tlgr %r2, %r15\n"
        "\tnill %r15, 0xfff0\n"
        "\taghi %r15, -160\n"
        "\tlghi %r0, 0\n"
        "\tstg %r0, 0(%r15)\n"
        "\tbrasl %r14, " OS_START_FN "\n"
        "\t.short 0\n"
        OS_START_TAIL);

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
#define OS_START_MIPS_CALL                     \
    "\tlui $25, %hi(" OS_START_FN ")\n"             \
    "\taddiu $25, $25, %lo(" OS_START_FN ")\n"      \
    "\tmove $4, $sp\n"                          \
    "\tli $8, -16\n"                            \
    "\tand $sp, $sp, $8\n"                      \
    "\taddiu $sp, $sp, -16\n"
#else
#define OS_START_MIPS_CALL                     \
    "\tlui $25, %highest(" OS_START_FN ")\n"        \
    "\tdaddiu $25, $25, %higher(" OS_START_FN ")\n" \
    "\tdsll $25, $25, 16\n"                     \
    "\tdaddiu $25, $25, %hi(" OS_START_FN ")\n"     \
    "\tdsll $25, $25, 16\n"                     \
    "\tdaddiu $25, $25, %lo(" OS_START_FN ")\n"     \
    "\tmove $4, $sp\n"                          \
    "\tdaddiu $8, $0, -16\n"                    \
    "\tand $sp, $sp, $8\n"
#endif
__asm__(OS_START_HEAD("@function")
        ".set push\n"
        ".set reorder\n"
        OS_START_SYM ":\n"
        "\tmove $fp, $0\n"
        OS_START_MIPS_CALL
        "\tjalr $25\n"
        "\tbreak\n"
        ".set pop\n"
        OS_START_TAIL);
#undef OS_START_MIPS_CALL

#else
#error "start_entry.h: no process entry for this Linux arch"
#endif

#undef OS_START_HEAD
#undef OS_START_TAIL
