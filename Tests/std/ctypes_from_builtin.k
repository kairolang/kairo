// std::ctypes re-exports builtin::ctypes, which declares the C types below
// every other library (os names them with no std in the build). One
// declaration each: a value written with std's name passes where builtin's
// is expected and the other way round, std's root names the character types
// too, and `long` follows the target through either path (64 bits on LP64,
// 32 on LLP64 Windows, where an i64 return narrows).

import builtin::ctypes as bct
import std
import std::ctypes

fn from_std(c: bct::c_char, w: bct::c_wchar, n: bct::size_t) -> ctypes::long {
    return (c as ctypes::long) + (w as ctypes::long) + (n as ctypes::long)
}

fn from_builtin(c: ctypes::c_char, l: ctypes::long) -> bct::long {
    return l + (c as bct::long)
}

fn narrow(x: i64) -> bct::long {
    return x
}

fn main() -> i32 {
    var c: ctypes::c_char = 65
    var s: std::c_char = c
    var b: bct::c_char = s
    var w: std::c_wchar = 66
    var n: ctypes::size_t = 3
    var l: bct::long = from_std(c, w, n)
    var r: ctypes::long = from_builtin(b, l)
    // compared, never cast: `as i32` is a redundant cast where long is i32
    if r != 199 || narrow(0) != 0 { return 1 }
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=LP64 --allow-empty
// LP64-NOT: {{error|warning}}
// RUN: { %kairo %s --type-check-only --target=x86_64-w64-windows-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=LLP64
// LLP64: ctypes_from_builtin.k:21:12: error [SC028E]: cannot convert 'i64' to 'i32'
// LLP64-NOT: {{error|warning}}
