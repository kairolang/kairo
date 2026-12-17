// @unchecked applies only to an `eval if` statement.

@unchecked fn g() -> i32 {
    return 1
}

@unchecked
class C {
    var x: i32
}

fn main() -> i32 {
    @unchecked if true {
    }

    return g()
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: misplaced.k:3:1: error [SC143E]: '@unchecked' applies only to an 'eval if' statement
// CHECK: misplaced.k:7:1: error [SC143E]: '@unchecked' applies only to an 'eval if' statement
// CHECK: misplaced.k:13:5: error [SC143E]: '@unchecked' applies only to an 'eval if' statement
