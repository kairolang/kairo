// A `finally` body runs when its block is left, after the code that follows
// it. An assignment in the body must not prove anything about that code:
// `v` here is still maybe null where it is read.
//
// The body's own write lands only where the body runs, at the exits of
// its block; the statements after the `finally` continue from the state at
// the `finally` itself, where `v` holds what `k` gave it. The error carries
// a note at the write in the body; finally_rest_changes.k checks the note
// lines.

fn read_after(k: i32?) -> i32 {
    var v: i32? = k
    finally { v = 1 }
    return v + 1
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: finally_body_write_after.k:14:12: error [SC265E]: 'v' may be null here
