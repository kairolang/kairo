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
#include <sys/thr.h>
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

} // namespace os

#endif
