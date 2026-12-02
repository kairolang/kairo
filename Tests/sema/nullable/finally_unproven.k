// A read of a nullable in a `finally` body needs a proof like a read in any
// block: a parameter never checked, a read after the check's block has
// ended, and a read after the body itself set it to null are errors. The
// run forms are codegen/nullable/finally_narrowed_before.k and
// finally_narrowed_inside.k.

class CI { fn bump(self) {} }

fn unchecked(ci: *CI?) {
    finally { ci->bump() }
}

fn after_test(ci: *CI?) {
    finally { if ci != &null { } ci->bump() }
}

fn set_in_body(ci: *CI?) {
    if ci == &null { return }
    finally { ci = &null; ci->bump() }
}

fn main() {}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK: finally_unproven.k:10:15: error [SC265E]: 'ci' may be null here
// CHECK: finally_unproven.k:14:34: error [SC265E]: 'ci' may be null here
// CHECK: finally_unproven.k:19:27: error [SC265E]: 'ci' is always null here
