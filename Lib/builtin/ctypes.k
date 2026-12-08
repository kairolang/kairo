/// --- The Kairo Project ------------------------- Lib/builtin/ctypes.k --- ///
///
///   The C and C++ types, by their C names: `ctypes::long`, `ctypes::size_t`,
///   `ctypes::double` and the rest, each the type the target's C gives that
///   name, and the character types `c_char`, `c_wchar`, `c_char16` and
///   `c_char8`. Users spell them `std::ctypes::long`; std re-exports them.
///
///   In builtin, below every other library: os declares the host's C
///   interfaces with them, and os builds with no std. Not re-exported from
///   builtin's root, so the prelude does not bring `int` or `long` into
///   every file.
///
///   Kairo's own integers and floats (`i8` to `i128`, `u8` to `u128`, `f32`,
///   `f64`) have one width on every target; only these follow the target.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

import base::c_char::*

/// C and C++'s plain `char`: neither `i8` (`signed char`) nor `u8`
/// (`unsigned char`), and signed or not as the target's C is. A C string is
/// `*const c_char`, which is `const char*` exactly, and a C `char` imports
/// as this. A character, not a number: `as` converts it to and from the
/// integers, and a literal takes it only in 0 through 127.
pub type c_char = __builtin_c_char

/// C++'s `wchar_t`: 32 bits on most targets and 16 on Windows, signed or
/// not as the target's C++ says. A C++ `wchar_t` imports as this, so
/// `const wchar_t*` is `*const c_wchar` and `f(wchar_t)` is an overload
/// apart from `f(int)`. Like `c_char`, a character, not a number: `as`
/// converts it to and from the integers, and a literal takes it only in
/// 0 through 0xFFFF, which fits it on every target.
pub type c_wchar = __builtin_c_wchar

/// C++'s `char16_t`: a UTF-16 code unit, 16 bits, unsigned. `as` to and
/// from the integers; a literal takes it in 0 through 0xFFFF.
pub type c_char16 = __builtin_c_char16

/// C++'s `char8_t`: a UTF-8 code unit, 8 bits, unsigned, a type apart from
/// `char` and `unsigned char` (`u8`). `as` to and from the integers; a
/// literal takes it in 0 through 255.
pub type c_char8 = __builtin_c_char8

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
