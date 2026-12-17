// Control for nested.k: in a taken @unchecked branch an unmarked nested
// `eval if` is checked as before.

@unchecked eval if !defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO___2) {
        import m::bad::inner
    }
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: nested_unmarked_in_taken.k:6:9: error [R011E]: failed to resolve import path 'm::bad::inner'
