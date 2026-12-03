// A macro invoked with more arguments than it has parameters is a macro
// expansion error (R008E), not the missing-arguments error (R006E).

macro one!(a) { a }

fn main() -> i32 {
    // CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [R008E]: macro 'one!' expects at most 1 arguments, got 2
    var x = one!(1, 2)
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
