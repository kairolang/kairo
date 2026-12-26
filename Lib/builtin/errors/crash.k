/// --- The Kairo Project ------------------- Lib/builtin/errors/crash.k --- ///
///
///   The crash path: the UnwrapFailed lang item and crash_with, both over
///   __builtin_crash_abort (rt/crash.c, or the program's
///   `@handler(crash)`). Not a panic: no `try` catches either. The parser
///   turns `crash!` into a call of crash_with.
///
///   SPDX-License-Identifier: Apache-2.0 WITH AdditionRef-Kairo-Runtime-exception
///   Copyright (c) 2026 Dhruvan Kartik
///
/// ------------------------------------------------------------------------ ///

ffi "c" import "rt/crash.h"

import base::intrinsics::__builtin_crash_abort
import string::*

/// Crashes with a compiler-built message; the `UnwrapFailed` lang item.
///
/// Called for `unwrap!` on null, a checked `as` into a closed enum that misses, a script global
/// read before its line ran, and an asserting downcast `p as *D` on the wrong dynamic type.
/// `msg[0..len)` is a literal the lowering built whole (the expression as written and its
/// file:line:col), so nothing is formatted at crash time. The runtime writes it and a newline to
/// stderr and aborts. `-> !` makes the failing arm `Never`. Not a panic: no `try` catches it and
/// it is in no panic set.
///
/// ### Parameters
/// - `msg`: Pointer to `len` bytes of message.
///   \safety `msg` must be valid for reads of `len` bytes (a null `msg` is an empty message).
pub fn unwrap_failed(msg: *const u8, len: usize) -> ! {
    __builtin_crash_abort(msg, len)
}

/// Writes `msg` and a newline to standard error (nothing when `msg` is empty), then aborts the
/// program. `crash!(msg)` calls it, and a program writes `crash!`.
///
/// A crash is not a panic: no `try` catches it, and a function that crashes needs no `panic` in
/// its signature. The call never returns, so its path needs no `return`. The first 4096 bytes of
/// the message are written.
///
/// \example
/// ```kairo
/// fn percent(part: i32, whole: i32) -> i32 {
///     if whole == 0 { crash!("percent of nothing") }
///     return part * 100 / whole
/// }
///
/// fn main() -> i32 { return percent(0, 4) }
/// ```
pub fn crash_with(msg: string = "") -> ! {
    __builtin_crash_abort(msg.data(), msg.size())
}
