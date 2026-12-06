// An unknown bare `NAME!` in an `eval if` branch only Sema can decide, in a
// file with no ffi import: R013E once if Sema keeps the branch, nothing if
// it discards it, in source order with the branch's other deferred
// diagnostics.

eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) || 1 == 2 {
    eval A: i32 = discarded_a!
} else {
    eval A: i32 = kept_a!
    compile_warn!("kept branch")
}

fn main() -> i32 { return A }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-NOT: discarded_a
// CHECK: unknown_bare_macro_open_branch.k:9:19: error [R013E]: unknown macro 'kept_a!' (macros must be defined or imported before use)
// CHECK-NOT: kept_a
// CHECK: unknown_bare_macro_open_branch.k:10:5: warning
// CHECK-SAME: kept branch
// CHECK-NOT: discarded_a
