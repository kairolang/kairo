// The same rules on an LLP64 target, where `long` is 32 bits: `1L` is a
// 32-bit int, `0xFFFFFFFFL` an unsigned long (a u32), `2147483648L` past
// long is a long long, the `i64` suffix of the Microsoft extensions is
// read, and an `LL` hex literal with its top bit set stays a long long, as
// MSVC types it. Each natural type is checked by a copy into a variable of
// that width, which a wider type would not convert to implicitly.

ffi "c" import "values_msvc.h"

eval if ULX! != 4294967295 { compile_error!("ULX") }
eval if BIGL! != 2147483648 { compile_error!("BIGL") }
eval if I64S! != 5 { compile_error!("I64S") }
eval if TOPLL! != -1 { compile_error!("TOPLL") }

fn check() -> i32 {
    var a        = ULX!
    var a32: u32 = a
    var b        = BIGL!
    var b64: i64 = b
    var c        = L1!
    var c32: i32 = c
    var d        = LL1!
    var d64: i64 = d
    return c32
}

fn main() -> i32 { return check() }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-msvc
// RUN: { %kairo %s --type-check-only --target=x86_64-pc-windows-msvc 2>&1 || true; } | %FileCheck %s --allow-empty --implicit-check-not="error [" --implicit-check-not="warning ["
