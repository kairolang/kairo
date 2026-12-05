/// --- The Kairo Project ---------------------- Lib/std/os/posix/module.k --- ///
///
///   std::os::posix: what macOS, FreeBSD and NetBSD share, each function
///   libc's own under its own name and C signature. It returns what libc
///   returns and reports errors the way libc does (-1 and errno, or an
///   error number as the result for pthread_* and posix_spawn*). What one OS
///   adds or does differently is in std::os::darwin, freebsd or netbsd.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    /// The constants `libc` takes, typed as their C parameters.
    pub import self::consts
    /// The libc functions every one of the three has with one signature.
    pub import self::libc
    /// The C types `libc` takes, as aliases.
    pub import self::types
}
