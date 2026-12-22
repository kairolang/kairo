// A closure's type is a fn type, and a fn type's set cannot name a generic
// parameter yet: the error is reported at the variable that holds it.
fn <E> through(e: E) panic(E) -> i32 {
    var give = fn (why: E) panic(E) -> i32 {
        panic why
    }

    return give(e)
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: generic_closure_set_param.k:4:9: error [SC116E]: a 'fn' type's panic set that depends on a generic parameter is not yet supported
