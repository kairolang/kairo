/// --- The Kairo Project -------------------- Lib/std/os/freebsd/module.k --- ///
///
///   std::os::freebsd: what FreeBSD adds to std::os::posix, or does with a
///   signature of its own. libc only: no raw system calls.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__FreeBSD__) {
    /// The constants FreeBSD defines beyond std::os::posix::consts.
    pub import self::consts
    /// The libc functions beyond std::os::posix::libc.
    pub import self::libc
    /// The C types beyond std::os::posix::types.
    pub import self::types
}
