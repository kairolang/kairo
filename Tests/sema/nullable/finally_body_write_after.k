// A `finally` body runs when its block is left, after the code that follows
// it. An assignment in the body must not prove anything about that code:
// `v` here is still maybe null where it is read.
//
// XFAIL: *
// A finally body is typed in place, so `v = 1` in it marks `v` non-null for
// the statements after the `finally`; the read is accepted and reads an
// empty nullable at run time. When this XPASSes, delete the XFAIL line; the
// check below is the real assertion.

fn read_after(k: i32?) -> i32 {
    var v: i32? = k
    finally { v = 1 }
    return v + 1
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: finally_body_write_after.k:14:12: error [SC265E]: 'v' may be null here
