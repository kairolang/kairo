/// --- The Kairo Project ----------------------------- Lib/std/cchars.k --- ///
///
///   The C and C++ character types: `c_char`, `c_wchar`, `c_char16` and
///   `c_char8`, builtin::ctypes' declarations. Re-exported from std's root,
///   so they are `std::c_char` etc., and from `std::ctypes` beside the other
///   C types.
///
///   A file of their own: std's root re-exports them, and every file that
///   imports std reads what the root re-exports from. `std::ctypes` names
///   C's `long` and `int` by those names, which only a compiler that knows
///   them accepts.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

pub import builtin::ctypes::{
    c_char,
    c_char16,
    c_char8,
    c_wchar,
}
