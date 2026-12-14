/* --- The Kairo Project ------------------- Lib/os/include/start.hh --- *
 *
 *   A process entry for a Linux program that talks to the kernel only
 *   through the raw syscall primitive (os::sys0..sys6 in linux.hh) and
 *   links no C runtime and no C library. Import it from the program's own
 *   file and build with the entry named:
 *
 *       ffi "c++" import "start.hh" as c        // also brings linux.hh
 *       kairo prog.k --target=<arch>-linux-musl --freestanding \
 *             --entry=_start --ffi-include=<std dir>/os/include
 *
 *   linux.hh needs the target's C headers, though no C library is linked.
 *   --freestanding finds a sysroot shipped with the toolchain but not one
 *   built on first use: for such a target add --sysroot=<root>, the path
 *   `ksys ensure <target>` prints.
 *
 *   _start reads argc, argv and envp off the initial stack, records them
 *   (os::start_record, start_record.hh: os::start_argc, os::start_argv,
 *   os::start_envp and os::start_auxv), calls the program's `fn main` as C
 *   main(argc, argv, envp), and passes main's result to exit_group. It
 *   never returns. A `fn main()` without parameters reads the record.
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
 *   The entry's assembly, per arch, is start_entry.h's.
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
#error "start.hh: Linux only"
#endif

#include "linux.hh"
#include "start_record.hh"

#include <stdint.h>

/* C++ may not name ::main, so main is reached under another name bound to
 * the same symbol. Kairo's `fn main` is C main; one without parameters
 * ignores the three arguments, which every Linux calling convention allows
 * (the caller owns the argument area). */
extern "C" int os_start_main(int, char **, char **) __asm__("main");

/* sp is the stack pointer the kernel entered _start with. Every slot of the
 * initial stack is one elf_addr_t, pointer sized (u32 on x32 and the other
 * compat ABIs): argc, argv[0..argc-1], 0, envp[...], 0, auxv
 * (fs/binfmt_elf.c create_elf_tables). */
extern "C" [[noreturn]] inline __attribute__((used)) void os_start_c(uintptr_t *sp) {
    int argc = (int)sp[0];
    char **argv = (char **)(sp + 1);
    char **envp = argv + argc + 1;
    os::start_record(argc, argv, envp, nullptr);
    int status = os_start_main(argc, argv, envp);
    for (;;)
        os::sys1(__NR_exit_group, status);
}

#define OS_START_SYM "_start"
#define OS_START_FN "os_start_c"
#include "start_entry.h"
#undef OS_START_SYM
#undef OS_START_FN

