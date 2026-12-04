// A malformed eval if condition gets the parser's error and nothing at the
// ffi import inside its branch: the condition has no `#if` form, so the
// import is not guarded.
eval if defined!(KAIRO_FFI_GUARD_ABSENT) && {
    ffi "c" import "fallback.h"
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-NOT: error
// CHECK:     malformed_cond.k:4:6: error [S056E]: expected '{' after 'if' condition
// CHECK-NOT: error
