import std::ctypes

fn narrow(x: i64) -> ctypes::long {
    return x
}

fn main() -> i32 {
    return narrow(5) as i32
}

// `ctypes::long` follows the target's C: 64 bits on LP64, where an i64 is
// one, and 32 on LLP64 Windows, where returning an i64 as it narrows.
// Kairo's i64 is 64 bits on both.
//
// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-linux-gnu
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: { %kairo %s --type-check-only --target=x86_64-unknown-linux-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=LP64 --allow-empty
// LP64-NOT: error
// RUN: { %kairo %s --type-check-only --target=x86_64-w64-windows-gnu 2>&1 || true; } | %FileCheck %s --check-prefix=LLP64
// LLP64: ctypes_long_width.k:4:12: error [SC028E]: cannot convert 'i64' to 'i32'
// LLP64-NOT: error
