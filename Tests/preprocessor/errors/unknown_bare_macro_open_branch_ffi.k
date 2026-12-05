// A bare `NAME!` in an `eval if` branch only Sema can decide, in a file
// that imports a C or C++ header: a C macro use, so the preprocessor files
// no R013E for it. Sema reports the use only where its literal is read: the
// kept branch's (no header defines it, so R013E, once), never the
// discarded one's. The branch's other deferred diagnostics are still
// reported once.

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
// CHECK: unknown_bare_macro_open_branch_ffi.k:14:19: error [R013E]: unknown macro 'kept_a!'
// CHECK: unknown_bare_macro_open_branch_ffi.k:15:5: warning
// CHECK-SAME: kept branch
// CHECK-NOT: kept branch
