// The `else` of an @unchecked chain is the taken arm when no condition
// holds: its import is checked, the skipped arms' are not.

@unchecked eval if defined!(__KAIRO_TEST_NO_SUCH_MACRO__) {
    import m::bad::first
} else if defined!(__KAIRO_TEST_NO_SUCH_MACRO___2) {
    import m::bad::second
} else {
    import m::bad::third
}

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK: chain_else_taken.k:9:5: error [R011E]: failed to resolve import path 'm::bad::third'
