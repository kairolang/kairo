/// --- The Kairo Project ---------------------------- Lib/std/os/module.k --- ///
///
///   std::os: the raw platform layer, one module per OS, each present only
///   when compiling for that OS. It returns what the OS returns (an error
///   code, never a panic or an allocation) and leaves policy to its callers.
///   Freestanding targets and wasm get no os.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

eval if defined!(__linux__) {
    /// Linux: raw syscalls (`linux::sys`) and libc (`linux::libc`).
    pub import self::linux
}

eval if defined!(__APPLE__) || defined!(__FreeBSD__) || defined!(__NetBSD__) {
    /// What macOS, FreeBSD and NetBSD share, through their libc.
    pub import self::posix
}

eval if defined!(__APPLE__) {
    /// macOS: libSystem beyond `posix`.
    pub import self::darwin
}

eval if defined!(__FreeBSD__) {
    /// FreeBSD: libc beyond `posix`.
    pub import self::freebsd
}

eval if defined!(__NetBSD__) {
    /// NetBSD: libc beyond `posix`.
    pub import self::netbsd
}

eval if defined!(_WIN32) {
    /// Windows: the Win32, NT and Winsock API (`windows::sys`) and the CRT
    /// calls that must go through the C runtime (`windows::crt`).
    pub import self::windows
}
