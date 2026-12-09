/* --- The Kairo Project ------------- Lib/os/include/start_hosted.cc --- *
 *
 *   The argument record of a hosted program (start_record.hh). The compiler
 *   links it into every program it links with the Kairo runtime, and its
 *   object goes first, so the init function below runs before every global
 *   initializer: on ELF by its priority, 101, ahead of the libraries' 102 to
 *   400 and the program's 401 and up; on Mach-O, which runs initializers in
 *   link order, by its place.
 *
 *   A wrapper around main would be too late: every initializer runs before
 *   main, and a global's initializer may read the arguments.
 *
 *   What each C library hands an init function:
 *     - macOS (dyld): argc, argv, envp and apple;
 *     - glibc and FreeBSD: argc, argv and envp, linked statically or not;
 *     - musl and NetBSD: nothing. By then environ is envp as the kernel
 *       laid it out on the initial stack (argc, argv[0..argc-1], a null,
 *       envp; the psABI's process initialization), so argv is found by
 *       walking down from environ to the slot that holds its own distance.
 *       A static link, which is every musl link Kairo makes, runs nothing
 *       before this that could move environ. Anything that did moved it off
 *       the stack, and the walk then records nothing rather than read
 *       memory that is not the stack.
 *   Windows and WASI build an empty object: their arguments are read from
 *   the OS when asked for.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#include "start_record.hh"

#if defined(__APPLE__)

__attribute__((constructor(101), used)) static void os_start_hosted(int argc, char **argv, char **envp,
                                                                    char **apple) {
    os::start_record(argc, argv, envp, apple);
}

#elif defined(__ELF__) && (defined(__GLIBC__) || defined(__FreeBSD__))

__attribute__((constructor(101), used)) static void os_start_hosted(int argc, char **argv, char **envp) {
    os::start_record(argc, argv, envp, nullptr);
}

#elif defined(__ELF__) && (defined(__linux__) || defined(__NetBSD__))

extern "C" char **environ;

__attribute__((constructor(101), used)) static void os_start_hosted() {
    char **envp = environ;
    // The initial stack lies above this frame; a moved environ (heap) does
    // not, and argv[argc] is the null just below envp.
    uintptr_t floor = (uintptr_t)__builtin_frame_address(0);
    if (envp == nullptr || (uintptr_t)envp <= floor || envp[-1] != nullptr) {
        return;
    }

    // argv[i] are pointers into the strings above the arrays, never a small
    // count, so the first slot equal to its distance k is argc.
    for (uintptr_t k = 0;; ++k) {
        char **at = envp - 2 - k;
        if ((uintptr_t)at <= floor) {
            return;
        }

        if ((uintptr_t)*at == k) {
            os::start_record((int)k, at + 1, envp, nullptr);
            return;
        }
    }
}

#endif
