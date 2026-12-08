/* --- The Kairo Project ------------------ Lib/os/include/netbsd.hh --- *
 *
 *   The C++ side of os::netbsd: NetBSD libc headers beyond the shared
 *   POSIX set, and the __futex system call, which libc has no wrapper for.
 *   Header-only, everything in namespace os.
 *
 *   Part of the Kairo Project, under the Apache License v2.0 with the
 *   Kairo Runtime Library Exception.
 *
 *   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
 *   Copyright (c) 2026 Dhruvan Kartik
 *
 * ------------------------------------------------------------------------ */

#pragma once

#if defined(__NetBSD__)

#include "bsd.hh"

#include <lwp.h>
#include <sys/futex.h>
#include <sys/random.h>
#include <sys/syscall.h>

#include "netbsd_values.hh"
namespace os {

/* __futex(2) through syscall(2): sys/syscall.h gives SYS___futex as
 * `int *uaddr, int op, int val, const struct timespec *timeout,
 * int *uaddr2, int val2, int val3`, the Linux futex ABI (sys/futex.h).
 * Returns -1 with errno set on failure, as syscall() does. */
inline int futex(int *uaddr, int op, int val, const struct timespec *timeout, int *uaddr2, int val2, int val3) {
    return syscall(SYS___futex, uaddr, op, val, timeout, uaddr2, val2, val3);
}

/* sys/futex.h spells these with __BIT()/__BITS(), function-like macros
 * NAME! cannot expand. */
constexpr int futex_private_flag = FUTEX_PRIVATE_FLAG;
constexpr int futex_clock_realtime = FUTEX_CLOCK_REALTIME;
constexpr int futex_bitset_match_any = FUTEX_BITSET_MATCH_ANY;

} // namespace os

#endif
