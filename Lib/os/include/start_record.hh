/* --- The Kairo Project ------------ Lib/os/include/start_record.hh --- *
 *
 *   What the process was started with, kept for its life: argc, argv and
 *   envp as the entry got them, the auxiliary vector on Linux and the apple
 *   strings on macOS. Every entry records them through os::start_record
 *   before the first global initializer of a library or a program runs:
 *
 *     - a hosted program: start_hosted.cc, linked into every hosted program
 *       on Linux, macOS, FreeBSD and NetBSD, from an init function at
 *       priority 101;
 *     - a program built --freestanding with start.hh as its entry: _start.
 *
 *   Nothing else writes them. Before the record, and in a library loaded
 *   into a program that is not Kairo's, argc is 0 and the pointers null.
 *   Windows (GetCommandLineW), WASI (args_get) and UEFI (the loaded image's
 *   options, from os_uefi_image) are read from the OS at any time and
 *   record nothing here.
 *
 *   argv and envp are the arrays the OS laid out, not copies: a later
 *   setenv changes environ, never start_envp.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#include <stdint.h>

/* Weak, not inline: an optimizer may fold a load of an inline variable to
 * its initializer when it evaluates a global initializer at compile time,
 * and every initializer reads these after the record has written them. A
 * weak definition may be replaced at link time, so its loads stay loads.
 * The includers' definitions merge into one. */
namespace os {
__attribute__((weak)) int start_argc;
__attribute__((weak)) char **start_argv;
__attribute__((weak)) char **start_envp;
/* Linux: the (type, value) pairs after envp's null, ending at AT_NULL. Each
 * slot is pointer sized (elf_addr_t), so 32 bits on x32 too. */
__attribute__((weak)) uintptr_t *start_auxv;
/* macOS: the strings dyld passes every initializer after envp. */
__attribute__((weak)) char **start_apple;

inline void start_record(int argc, char **argv, char **envp, char **apple) {
    start_argc  = argc;
    start_argv  = argv;
    start_envp  = envp;
    start_apple = apple;
#if defined(__linux__)
    // the kernel puts auxv right after envp's terminator
    // (fs/binfmt_elf.c create_elf_tables)
    char **p = envp;
    while (*p) {
        ++p;
    }
    start_auxv = (uintptr_t *)(p + 1);
#endif
}
} // namespace os
