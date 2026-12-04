// A guard sees the macros of every unguarded ffi import in the file,
// wherever that import sits: Sema's defined! does, and a file's
// declarations have no order. late_config.h, imported below both
// branches, defines KAIRO_FFI_GUARD_LATE.
eval if defined!(KAIRO_FFI_GUARD_LATE) {
    ffi "c" import "late_guarded.h"
    fn f() -> i32 { return guarded_value() }
} else {
    fn f() -> i32 { return 0 }
}

// twice.h is imported first under a false guard and again, after
// late_config.h, under a true one: it is read.
eval if defined!(KAIRO_FFI_GUARD_ABSENT) {
    ffi "c" import "twice.h"
}

ffi "c" import "late_config.h"

eval if defined!(KAIRO_FFI_GUARD_LATE) {
    ffi "c" import "twice.h"
    fn g() -> i32 { return twice_value() }
} else {
    fn g() -> i32 { return 0 }
}

fn main() -> i32 { return f() + g() + late_value() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 12
