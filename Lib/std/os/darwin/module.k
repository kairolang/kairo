/// --- The Kairo Project --------------------- Lib/std/os/darwin/module.k --- ///
///
///   std::os::darwin: what macOS adds to std::os::posix, or does with a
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
    /// The constants macOS defines beyond std::os::posix::consts.
    pub import self::consts
    /// The libSystem functions beyond std::os::posix::libc.
    pub import self::libc
}
