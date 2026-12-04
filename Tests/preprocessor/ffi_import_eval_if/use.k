// An ffi import inside an `eval if` branch whose condition only clang's
// macros decide is read only where the branch is taken. The untaken
// branch's header #errors if it is read at all.
ffi "c" import "feature.h"

eval if defined!(KAIRO_FFI_GUARD_ABSENT) {
    ffi "c" import "wrong_target.h"
    fn picked() -> i32 { return wrong_value() }
} else {
    ffi "c" import "fallback.h"
    fn picked() -> i32 { return fallback_value() }
}

// A guard sees the macros of every unguarded ffi import (feature.h).
eval if defined!(KAIRO_FFI_GUARD_FEATURE) && !defined!(KAIRO_FFI_GUARD_ABSENT) {
    ffi "c" import "needs_feature.h"
    fn more() -> i32 { return needs_value() }
} else {
    fn more() -> i32 { return 0 }
}

eval if !defined!(KAIRO_FFI_GUARD_FEATURE) {
    ffi "c" import "wrong_target.h"
}

fn main() -> i32 { return picked() + more() + feature_value() }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG --allow-empty
// DIAG-NOT: {{error|warning}}

// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe; test $? -eq 10
