// A `finally` body runs at every exit of its block, so a check before the
// `finally` proves a read in its body only if it still holds at each of
// those exits. Here the parameter is set to null (or maybe null) after the
// `finally`, so the read in the body may see null and must be rejected.
//
// The body is typed from the state at the `finally` less every place the
// rest of the block may change anywhere in it, since a panic may leave the
// block between any two statements. Each error carries two notes, the
// change and the exit the body runs at; finally_rest_changes.k checks the
// note lines.

class CI { fn bump(self) {} }

fn later_null(ci: *CI?) {
    if ci == &null { return }
    finally { ci->bump() }
    ci = &null
}

fn later_maybe(ci: *CI?, d: *CI?) {
    if ci == &null { return }
    finally { ci->bump() }
    if d == &null { ci = d }
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: finally_null_at_exit.k:16:15: error
// CHECK: finally_null_at_exit.k:22:15: error
