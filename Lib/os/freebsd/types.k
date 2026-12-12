/// --- The Kairo Project --------------------- Lib/os/freebsd/types.k --- ///
///
///   The C types os::freebsd adds to os::posix, as aliases,
///   and the CPU_* set macros as functions.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__FreeBSD__) {
    ffi "c++" import "../include/freebsd.hh" as c

    /// `cpuset_t`, for cpuset_getaffinity.
    pub type CpuSet = c::cpuset_t

    /// `struct _umtx_time`, the timeout of a umtx wait: a timespec, UMTX_ABSTIME
    /// or 0, and the clock.
    pub type UmtxTime = c::_umtx_time

    /// `struct itimerspec`, for timerfd_settime.
    pub type Itimerspec = c::itimerspec

    /// The head of one inotify record (FreeBSD 15 and later): `wd`, `mask`,
    /// `cookie`, `len`; the name's `len` bytes follow it.
    pub type InotifyEventHead = c::os::inotify_event_head

    pub inline fn cpu_count(set: unsafe *const CpuSet) unsafe -> i32 {
        return c::os::cpu_count(set)
    }

    pub inline fn cpu_zero(set: unsafe *CpuSet) unsafe {
        c::os::cpu_zero(set)
    }

    pub inline fn cpu_set(cpu: i32, set: unsafe *CpuSet) unsafe {
        c::os::cpu_set(cpu, set)
    }

    pub inline fn cpu_isset(cpu: i32, set: unsafe *const CpuSet) unsafe -> bool {
        return c::os::cpu_isset(cpu, set)
    }
}
