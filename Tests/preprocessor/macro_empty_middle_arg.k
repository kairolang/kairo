// An empty argument between two commas is an argument, so `add!(1,,2)` has
// three and is R008E. The failed expansion reports that once: the statement
// around it gets no "expected expression" of its own, nor does the next one.

macro add!(a, b) { a + b }

fn main() -> i32 {
    // CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [R008E]: macro 'add!' expects at most 2 arguments, got 3
    var x = add!(1,,2)
    // CHECK: :[[@LINE+1]]:{{[0-9]+}}: error [R006E]: macro 'add!' expects at least 2 arguments, got 1
    var y = add!(1)
    return 0
}

// CHECK-NOT: S052E

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --error-format=basic 2>&1 || true; } | %FileCheck %s
