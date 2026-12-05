/// --- The Kairo Project --------------------- Lib/std/os/freebsd/types.k --- ///
///
///   The C types std::os::freebsd adds to std::os::posix::types, as aliases,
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
    ffi "c++" import "../include/kos/freebsd.hh" as c

    /// `cpuset_t`, for cpuset_getaffinity.
    pub type CpuSet = c::cpuset_t

    pub inline fn cpu_count(set: unsafe *const CpuSet) unsafe -> i32 {
        return c::kos::cpu_count(set)
    }

    pub inline fn cpu_zero(set: unsafe *CpuSet) unsafe {
        c::kos::cpu_zero(set)
    }

    pub inline fn cpu_set(cpu: i32, set: unsafe *CpuSet) unsafe {
        c::kos::cpu_set(cpu, set)
    }

    pub inline fn cpu_isset(cpu: i32, set: unsafe *const CpuSet) unsafe -> bool {
        return c::kos::cpu_isset(cpu, set)
    }
}
