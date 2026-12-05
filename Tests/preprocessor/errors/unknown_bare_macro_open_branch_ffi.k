// A bare `NAME!` in an `eval if` branch only Sema can decide, in a file
// that imports a C or C++ header: a C macro use, so the preprocessor files
// no R013E for Sema even when the branch is kept, and the branch's other
// deferred diagnostics are still reported once.

ffi "c" import "unknown_bare_macro.h"

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    eval A: i32 = discarded_a!
    compile_warn!("discarded branch")
} else {
    eval A: i32 = kept_a!
    compile_warn!("kept branch")
}

fn main() -> i32 { return A }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=R013E --implicit-check-not=discarded
// CHECK: unknown_bare_macro_open_branch_ffi.k:13:5: warning
// CHECK-SAME: kept branch
// CHECK-NOT: kept branch
