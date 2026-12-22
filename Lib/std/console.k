/// --- The Kairo Project ---------------------------- Lib/std/console.k --- ///
///
///   The write std::io makes on a target with a console and no C library
///   (UEFI, legacy BIOS), through sys's console. A file of its own, with no
///   ffi import and a condition of `defined!` alone: the preprocessor
///   decides such a condition, so a hosted program that imports std::io
///   does not read sys::handle and what it imports.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// io.k's SYS_CONSOLE, spelled out. @unchecked: a hosted program does not look sys up, so it
// prints in a tree with no lib/sys.
@unchecked
eval if !defined!(__unix__) && !defined!(_WIN32) && !defined!(__APPLE__) && !defined!(__wasi__)
    && (defined!(__UEFI__) || defined!(__kairo_env_code16__) || defined!(__i386__) || defined!(__x86_64__)) {
    import sys::handle

    /// One write to standard handle `fd`: the bytes taken, 0 on an error.
    pub fn write(fd: i32, bytes: [const u8;]) -> usize {
        try {
            return handle::write(
                handle::RawHandle { value: fd as isize },
                bytes,
            )
        } catch {
            return 0
        }
    }
} else {
    // Declared on every target, so a call elsewhere is refused with a reason.
    @unavailable("std::console exists on UEFI and BIOS, where std::io writes through it: use std::io")
    pub fn write(fd: i32, bytes: [const u8;]) -> usize
}
