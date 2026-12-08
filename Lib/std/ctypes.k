/// --- The Kairo Project ----------------------------- Lib/std/ctypes.k --- ///
///
///   The C and C++ types, by their C names: `ctypes::long`, `ctypes::size_t`,
///   `ctypes::double` and the rest, each the type the target's C gives that
///   name, and the character types `c_char`, `c_wchar`, `c_char16` and
///   `c_char8`. Declared in builtin::ctypes, below os, which names them
///   too; these are the same declarations.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The C types, re-exported from `builtin::ctypes`, which os declares the
/// host's C interfaces with. `long` and `ulong` are 64 bits where C's
/// `long` is and 32 where it is 32 (Windows, every 32-bit target),
/// `longdouble` is the target's `long double`, and the others have one
/// Kairo type on every target. Each re-exported item is documented in the
/// core library reference.
pub import builtin::ctypes::{
    c_char,
    c_char16,
    c_char8,
    c_wchar,
    double,
    float,
    int,
    intptr_t,
    long,
    longdouble,
    longlong,
    ptrdiff_t,
    schar,
    short,
    size_t,
    ssize_t,
    uchar,
    uint,
    uintptr_t,
    ulong,
    ulonglong,
    ushort,
}
