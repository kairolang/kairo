/// --- The Kairo Project ----------------------------- Lib/std/ctypes.k --- ///
///
///   The C and C++ types, by their C names: `ctypes::long`, `ctypes::size_t`,
///   `ctypes::double` and the rest, each the type the target's C gives that
///   name, and the character types `c_char`, `c_wchar`, `c_char16` and
///   `c_char8` (std/cchars.k).
///
///   Kairo's own integers and floats (`i8` to `i128`, `u8` to `u128`, `f32`,
///   `f64`) have one width on every target; only these follow the target.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

/// The C and C++ character types, which std's root re-exports too.
pub import cchars::{
    c_char,
    c_char16,
    c_char8,
    c_wchar,
}

/// C's `signed char`: `i8` on every target.
pub type schar = i8

/// C's `unsigned char`: `u8` on every target.
pub type uchar = u8

/// C's `short`: `i16` on every target.
pub type short = i16

/// C's `unsigned short`: `u16` on every target.
pub type ushort = u16

/// C's `int`: `i32` on every target.
pub type int = i32

/// C's `unsigned int`: `u32` on every target.
pub type uint = u32

/// C's `long`: `i64` where `long` is 64 bits (64-bit Linux, macOS, the
/// BSDs) and `i32` where it is 32 (Windows, every 32-bit target). A
/// function declared with it is the C function that takes `long`, so
/// `fn labs(x: ctypes::long) -> ctypes::long` in an `ffi "c"` block agrees
/// with the C library's `labs` on every target. The `i64` written here is
/// only what parses: the compiler gives the name the target's type.
pub type long = i64

/// C's `unsigned long`: `u64` or `u32`, as `long` is 64 or 32 bits.
pub type ulong = u64

/// C's `long long`: `i64` on every target, and the C type `long long` in a
/// declaration, also where `long` is the 64-bit type `i64` stands for.
pub type longlong = i64

/// C's `unsigned long long`: `u64` on every target, and the C type
/// `unsigned long long` in a declaration.
pub type ulonglong = u64

/// C's `float`: `f32` on every target.
pub type float = f32

/// C's `double`: `f64` on every target.
pub type double = f64

/// C's `long double`: `f80` where it is the x87 format (x86 Linux, MinGW),
/// `f64` where it is binary64 (MSVC targets, macOS on arm64), `f128` where
/// it is IEEE quad (64-bit Arm Linux). The `f64` written here is only what
/// parses: the compiler gives the name the target's type.
pub type longdouble = f64

/// C's `size_t`: `usize`.
pub type size_t = usize

/// POSIX's `ssize_t`: `isize`.
pub type ssize_t = isize

/// C's `ptrdiff_t`: `isize`.
pub type ptrdiff_t = isize

/// C's `intptr_t`: `isize`.
pub type intptr_t = isize

/// C's `uintptr_t`: `usize`.
pub type uintptr_t = usize
