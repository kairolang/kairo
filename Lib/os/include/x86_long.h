/* --- The Kairo Project -------------------- Lib/os/include/x86_long.h --- *
 *
 *   The one way into long mode of the os layer, shared by the 32-bit entry
 *   of an x86_64 Multiboot image (multiboot64.c) and the trampoline that
 *   starts the other cores (thread_rt.c). Each includes it and spells the
 *   stage under a name of its own with OS_X86_LONG_STAGE(name): one text,
 *   no symbol either object needs from the other.
 *
 *   The stage is 32-bit code, entered in protected mode with paging off,
 *   flat segments, a stack, and a GDT loaded whose selector DX is a 64-bit
 *   code segment:
 *
 *     EDI   the top-level page table, below 4 GiB (CR3)
 *     ESI   the 64-bit code to go on at, below 4 GiB and mapped one to one
 *     EDX   its code selector
 *     ECX   bit 0: the table is a 5-level one (CR4.LA57)
 *
 *   It turns PAE on (LA57 too when asked), SSE (CR0.MP and NE, CR4.OSFXSR
 *   and OSXMMEXCPT, CR0.EM and TS off: compiled 64-bit code uses SSE
 *   anywhere), EFER.LME, and EFER.NXE where CPUID has it (a table with NX
 *   bits faults without it), then paging, and far-returns into ESI. EBX,
 *   EBP and ESP come through unchanged. Position-independent, so it runs
 *   wherever the image is.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#ifndef KAIRO_OS_X86_LONG_H
#define KAIRO_OS_X86_LONG_H

#define OS_X86_LONG_STAGE(name)                                                                                        \
    ".code32\n"                                                                                                        \
    name ":\n"                                                                                                         \
    "  pushl %edx\n"                                                                                                   \
    "  pushl %esi\n"                                                                                                   \
    "  pushl %ebx\n"                                                                                                   \
    "  movl %cr4, %eax\n"                                                                                              \
    "  orl $0x620, %eax\n"                                                                                             \
    "  testl $1, %ecx\n"                                                                                               \
    "  jz 1f\n"                                                                                                        \
    "  orl $0x1000, %eax\n"                                                                                            \
    "1:\n"                                                                                                             \
    "  movl %eax, %cr4\n"                                                                                              \
    "  movl %edi, %cr3\n"                                                                                              \
    "  xorl %edi, %edi\n"                                                                                              \
    "  movl $0x80000000, %eax\n"                                                                                       \
    "  cpuid\n"                                                                                                        \
    "  cmpl $0x80000001, %eax\n"                                                                                       \
    "  jb 2f\n"                                                                                                        \
    "  movl $0x80000001, %eax\n"                                                                                       \
    "  cpuid\n"                                                                                                        \
    "  andl $0x100000, %edx\n"                                                                                         \
    "  shrl $9, %edx\n"                                                                                                \
    "  movl %edx, %edi\n"                                                                                              \
    "2:\n"                                                                                                             \
    "  movl $0xC0000080, %ecx\n"                                                                                       \
    "  rdmsr\n"                                                                                                        \
    "  orl $0x100, %eax\n"                                                                                             \
    "  orl %edi, %eax\n"                                                                                               \
    "  wrmsr\n"                                                                                                        \
    "  movl %cr0, %eax\n"                                                                                              \
    "  andl $0x9FFFFFF3, %eax\n"                                                                                       \
    "  orl $0x80010023, %eax\n"                                                                                        \
    "  movl %eax, %cr0\n"                                                                                              \
    "  popl %ebx\n"                                                                                                    \
    "  lret\n"

#endif
