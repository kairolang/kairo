// Raw allocation in the documented spelling: the allocation attributes
// @alloc(size:, align:) and @free(size:, align:) p (library/std mem,
// attributes-builtin). They have no function form. Typed access casts the
// unsafe *u8 to unsafe *i32 inside an unsafe context.

import std

fn main() -> i32 {
    var raw: unsafe *i32 = unsafe (@alloc(size: sizeof i32 * 2, align: alignof i32) as unsafe *i32)
    unsafe { *raw = 40 }
    unsafe { *(raw + 1) = 2 }
    var r: i32
    unsafe { r = *raw + *(raw + 1) }
    unsafe { @free(size: sizeof i32 * 2, align: alignof i32) (raw as unsafe *u8) }
    return r
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 42
