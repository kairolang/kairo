/* --- The Kairo Project ----------------- Lib/os/include/freebsd.hh --- *
 *
 *   The C++ side of os::freebsd: FreeBSD libc headers beyond the shared
 *   POSIX set (umtx, cpuset, process descriptors, getrandom, the pthread
 *   extensions), and their function-like macros as functions. Header-only,
 *   everything in namespace os.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__FreeBSD__)

#include "bsd.hh"

#include <pthread_np.h>
#include <sys/auxv.h>
#include <sys/cpuset.h>
#include <sys/procdesc.h>
#include <sys/random.h>
#include <sys/syscall.h>
#include <sys/thr.h>
#include <sys/timerfd.h>
#include <sys/umtx.h>

#include "freebsd_values.hh"
namespace os {

/* CPU_COUNT and friends are macros over the bitset (sys/cpuset.h). */
inline int cpu_count(const cpuset_t *s) { return CPU_COUNT(s); }
inline void cpu_zero(cpuset_t *s) { CPU_ZERO(s); }
inline void cpu_set(int cpu, cpuset_t *s) { CPU_SET(cpu, s); }
inline bool cpu_isset(int cpu, const cpuset_t *s) { return CPU_ISSET(cpu, s); }

/* thr_self(2) writes a long; it cannot fail for a valid pointer. */
inline long long thr_self_id() {
    long id = 0;
    thr_self(&id);
    return id;
}

/* inotify, FreeBSD 15 and later. A build reads the 14.4 floor's headers and
 * links its libc, which have neither the calls nor their symbols: they go
 * through syscall(2), the numbers coming from os::freebsd (taken from FreeBSD
 * 15's sys/syscall.h), and inotify_init1 through __specialfd as FreeBSD's libc
 * does it (lib/libc/gen/inotify.c). Below 15, __specialfd fails with EINVAL
 * and the numbered calls with ENOSYS. */
constexpr int specialfd_inotify = 2; /* sys/specialfd.h, FreeBSD 15 */

inline int inotify_init1(int flags) {
    struct {
        int flags;
    } args = {flags};
    return ::syscall(SYS___specialfd, specialfd_inotify, &args, sizeof args);
}

inline int inotify_add_watch_at(int nr, int fd, int dfd, const char *path, unsigned mask) {
    return ::syscall(nr, fd, dfd, path, mask);
}

inline int inotify_rm_watch(int nr, int fd, int wd) {
    return ::syscall(nr, fd, wd);
}

} // namespace os

#endif
