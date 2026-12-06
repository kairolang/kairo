/// --- The Kairo Project -------------------- Lib/os/freebsd/module.k --- ///
///
///   os::freebsd: what FreeBSD adds to os::posix, or does with a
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
    /// The constants FreeBSD defines beyond os::posix.
    priv import self::consts
    pub import self::consts::*
    /// The libc functions beyond os::posix.
    priv import self::libc
    pub import self::libc::*
    /// The C types beyond os::posix.
    priv import self::types
    pub import self::types::*
}
