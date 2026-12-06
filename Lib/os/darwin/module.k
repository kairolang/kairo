/// --- The Kairo Project --------------------- Lib/os/darwin/module.k --- ///
///
///   os::darwin: what macOS adds to os::posix, or does with a
///   signature of its own. libSystem only: no raw system calls.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__APPLE__) {
    /// The constants macOS defines beyond os::posix.
    priv import self::consts
    pub import self::consts::*
    /// The libSystem functions beyond os::posix.
    priv import self::libc
    pub import self::libc::*
}
