/// --- The Kairo Project --------------------- Lib/os/netbsd/module.k --- ///
///
///   os::netbsd: what NetBSD adds to os::posix, or does with a
///   signature of its own. libc only, plus the __futex system call.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__NetBSD__) {
    /// The constants NetBSD defines beyond os::posix.
    priv import self::consts
    pub import self::consts::*
    /// The libc functions beyond os::posix.
    priv import self::libc
    pub import self::libc::*
}
