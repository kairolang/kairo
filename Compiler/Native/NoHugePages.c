/* --- The Kairo Project ------------------ Compiler/Native/NoHugePages.c --- */
/*
 *   madvise for the toolchain's own processes, Linux. their allocator advises every arena it reserves
 *   MADV_HUGEPAGE and the compiler touches its heap sparsely, so whole huge pages stay resident behind
 *   little data. this definition wins over the C library's and turns that one advice into
 *   MADV_NOHUGEPAGE. the advice is per mapping and does not pass to a program a tool starts
 *   (PR_SET_THP_DISABLE does, over fork and exec). build.py links it into the tools only, a program
 *   built by kairo keeps the host's page size.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 */
#define _DEFAULT_SOURCE 1 /* madvise, MADV_* and syscall under a strict -std=c* */

#include <sys/mman.h>
#include <sys/syscall.h>
#include <unistd.h>

int madvise(void *addr, size_t len, int advice) {
    return (int)syscall(SYS_madvise, addr, len, advice == MADV_HUGEPAGE ? MADV_NOHUGEPAGE : advice);
}
