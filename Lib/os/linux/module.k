/// --- The Kairo Project ---------------------- Lib/os/linux/module.k --- ///
///
///   os::linux: the raw Linux layer. `sys` traps into the kernel
///   directly; `libc` is what goes through glibc or musl (threads, spawn,
///   signal handlers, the dynamic loader, exit, DNS). Both re-export the
///   constants and types they take.
///
///   Oldest kernel: 4.19 on 64-bit arches, 5.1 on 32-bit ones. A 32-bit arch
///   uses only the 64-bit-time (time64) calls and the SO_*_NEW socket options,
///   which arrived in 5.1. A call newer than the floor returns -ENOSYS on a
///   kernel that lacks it.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__linux__) {
    /// The constants `sys` and `libc` take, typed as their C parameters.
    priv import self::consts
    pub import self::consts::*
    /// The libc-backed part of the platform.
    priv import self::libc
    pub import self::libc::*
    /// Raw system calls: the kernel's result, -errno on failure.
    priv import self::sys
    pub import self::sys::*
    /// The C types `sys` and `libc` take, as aliases.
    priv import self::types
    pub import self::types::*
}
