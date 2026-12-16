// A null test or a comparison with null of a pointer-holding local reads the
// pointer's null-ness and keeps no copy of it, so it is no escape: a call
// after `p?` or `p == null` leaves a checked `x` narrowed (nullables.mdx,
// What makes it maybe null again). A real escape of the same local still
// weakens `x`, and so does a write through it. Each `ok_*` has no error;
// each `bad_*` one, at the marked read.

fn noop() { }
fn keep(p: (*(i32?))?) { }

fn ok_postfix_test() -> i32 {
    var x: i32? = 1
    var p: (*(i32?))? = &x
    if p? { noop() }
    if x? {
        noop()
        return x + 0
    }
    return 0
}

fn ok_equals_null() -> i32 {
    var x: i32? = 2
    var p: (*(i32?))? = &x
    if p == null { return 0 }
    if x? {
        noop()
        return x + 0
    }
    return 0
}

fn ok_not_equals_null() -> i32 {
    var x: i32? = 3
    var p: (*(i32?))? = &x
    if p != null { noop() }
    if x? {
        noop()
        return x + 0
    }
    return 0
}

fn ok_null_on_the_left() -> i32 {
    var x: i32? = 4
    var p: (*(i32?))? = &x
    if null == p { return 0 }
    if x? {
        noop()
        return x + 0
    }
    return 0
}

fn bad_escape_after_test() -> i32 {
    var x: i32? = 5
    var p: (*(i32?))? = &x
    if p? { noop() }
    keep(p)
    if x? {
        noop()
        return x + 0
    }
    return 0
}

fn bad_write_after_test() -> i32 {
    var x: i32? = 6
    var p: (*(i32?))? = &x
    if p? { *p = null }
    return x + 0
}

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --check-prefix=DIAG
// DIAG-NOT: {{error|warning}}
// DIAG: carrier_null_test_no_escape.k:62:16: error [SC265E]: 'x' may be null here; check it with 'if x?' first
// DIAG-NEXT: carrier_null_test_no_escape.k:59:10: note [{{.*}}]: a pointer to 'x' escapes here; any call after it, or a write through it, may change 'x'
// DIAG-NOT: {{error|warning}}
// DIAG: carrier_null_test_no_escape.k:71:12: error [SC265E]: 'x' may be null here; check it with 'if x?' first
// DIAG-NEXT: carrier_null_test_no_escape.k:70:13: note [{{.*}}]: 'x' may be changed here, through a pointer to it
// DIAG-NOT: {{error|warning}}
