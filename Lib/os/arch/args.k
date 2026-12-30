/// --- The Kairo Project ------------------------ Lib/os/arch/args.k --- ///
///
///   os::arch::args: the program's arguments on a target whose os layer
///   supplies the runtime (UEFI, a machine with no OS; include/args.h), where
///   sys::args is built on them. The start code reads them from the loader
///   before the program runs. `PRESENT` says whether the target has them.
///
///   Part of the Kairo Project, under the Apache License v2.0 with the
///   Kairo Runtime Library Exception.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

// where the driver links the runtime: UEFI, and an ELF build with no OS for
// x86, aarch64 or riscv64
eval if defined!(__UEFI__)
     || defined!(__ELF__) && !defined!(__unix__)
     && (defined!(__i386__) || defined!(__x86_64__)
         || defined!(__LP64__) && (defined!(__aarch64__) || defined!(__riscv))) {
    ffi "c++" import "../include/args.h" as c

    import builtin::ctypes::c_char

    /// The arguments are there on this target.
    pub eval PRESENT: bool = true

    /// How many there are: at least 1, argument 0.
    pub inline fn count() -> i32 {
        return c::os_args_count()
    }

    /// `count()` zero-terminated strings, then null.
    pub inline fn vector() -> unsafe *unsafe *c_char {
        return c::os_args_vector()
    }
} else {
    /// No loader to ask on this target.
    pub eval PRESENT: bool = false
}
