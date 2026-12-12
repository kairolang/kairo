/* --- The Kairo Project ------------------ Lib/os/include/multiboot64.c --- *
 *
 *   The start of an x86_64 --image=multiboot2 kernel. A Multiboot loader
 *   enters in 32-bit protected mode, paging off, with the magic in EAX and
 *   the information structure's address in EBX; this file's 32-bit code
 *   (first in the image, the ELF's entry) takes a stack, maps the low
 *   4 GiB one to one with 2 MiB pages, loads a GDT with a 64-bit code
 *   segment, goes through the long-mode stage (x86_long.h), and calls the
 *   entry the image script names __kairo_entry with the magic and the
 *   address as its two arguments; a return halts. Whatever the image's
 *   start code is (legacy_start.cc's, or a --freestanding program's own
 *   entry) then runs in long mode on those tables, which also leave every
 *   page below 4 GiB where it is for the cores the scheduler starts.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------- */

#include <stdint.h>

#include "x86_long.h"

#if defined(__x86_64__)

/* PML4, PDPT and four page directories, zeroed by the code below: a
 * loader that skips .bss leaves anything there */
static uint64_t      os_mb64_pt[6 * 512] __attribute__((aligned(4096), used));
static unsigned char os_mb64_stack[16384] __attribute__((aligned(16), used));
/* null, 64-bit code (0x08), flat data (0x10) */
static const uint64_t os_mb64_gdt[3] __attribute__((aligned(8), used)) = {0, 0x00AF9A000000FFFFull, 0x00CF92000000FFFFull};

__asm__(".section .text.kairo_mb64,\"ax\",@progbits\n"
        ".globl os_mb64_entry\n"
        ".code32\n"
        "os_mb64_entry:\n"
        "  cli\n"
        "  cld\n"
        "  movl $os_mb64_stack+16384, %esp\n"
        "  movl %eax, %ebp\n"
        "  movl $os_mb64_pt, %edi\n"
        "  movl $(6 * 1024), %ecx\n"
        "  xorl %eax, %eax\n"
        "  rep stosl\n"
        /* PML4[0] -> PDPT, PDPT[0..3] -> the directories */
        "  movl $os_mb64_pt, %edi\n"
        "  leal 0x1003(%edi), %eax\n"
        "  movl %eax, (%edi)\n"
        "  leal 0x2003(%edi), %eax\n"
        "  xorl %ecx, %ecx\n"
        "1:\n"
        "  movl %eax, 0x1000(%edi,%ecx,8)\n"
        "  addl $0x1000, %eax\n"
        "  incl %ecx\n"
        "  cmpl $4, %ecx\n"
        "  jne 1b\n"
        /* 2048 entries of 2 MiB: present, writable, large */
        "  movl $0x83, %eax\n"
        "  xorl %ecx, %ecx\n"
        "2:\n"
        "  movl %eax, 0x2000(%edi,%ecx,8)\n"
        "  movl %ecx, %edx\n"
        "  shrl $11, %edx\n"
        "  movl %edx, 0x2004(%edi,%ecx,8)\n"
        "  addl $0x200000, %eax\n"
        "  incl %ecx\n"
        "  cmpl $2048, %ecx\n"
        "  jne 2b\n"
        "  lgdtl os_mb64_gdtr\n"
        "  movl $os_mb64_long, %esi\n"
        "  movl $0x08, %edx\n"
        "  xorl %ecx, %ecx\n"
        "  jmp os_mb64_stage\n"
        OS_X86_LONG_STAGE("os_mb64_stage")
        ".code64\n"
        "os_mb64_long:\n"
        "  movl $0x10, %eax\n"
        "  movl %eax, %ds\n"
        "  movl %eax, %es\n"
        "  movl %eax, %ss\n"
        "  xorl %eax, %eax\n"
        "  movl %eax, %fs\n"
        "  movl %eax, %gs\n"
        /* writing a 32-bit register clears the upper half the switch
         * left undefined */
        "  movl %esp, %esp\n"
        "  movl %ebp, %edi\n"
        "  movl %ebx, %esi\n"
        "  call __kairo_entry\n"
        "3:\n"
        "  cli\n"
        "  hlt\n"
        "  jmp 3b\n"
        ".section .rodata,\"a\",@progbits\n"
        ".p2align 3\n"
        "os_mb64_gdtr:\n"
        "  .word 23\n"
        "  .long os_mb64_gdt\n"
        ".text\n");

#endif
