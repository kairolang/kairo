// After `if ptr == &null { return }`, an `as` cast reads the narrowed
// `*B` as member access there does. A cast that changes the pointee
// is still an error, narrowed or not.

class A { var y: i32 = 0 }
class B { var x: i32 = 7 }

fn raw(ptr: *B?) -> unsafe *B {
    if ptr == &null { return &null }
    var a = ptr->x
    return unsafe (ptr as unsafe *B)
}

fn unproven(ptr: *B?) -> unsafe *A {
    return unsafe (ptr as unsafe *A)
}

fn main() -> i32 {
    var b = B()
    return unsafe raw(&b)->x
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|warning}}
// DIAG: cast_narrowed_nullable.k:15:20: error [SC091E]: cannot cast '*B?' to 'unsafe *A': a nullable pointer becomes raw only with its own pointee or as 'unsafe *void'
// DIAG-NOT: {{error|warning}}
