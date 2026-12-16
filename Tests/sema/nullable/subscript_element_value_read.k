// The value of a nullable element of a list is read where no check can have
// narrowed it: a null check does not follow a subscript, and the error says
// so, as it does for `items[i].cache`.

fn plain(xs: [i32?], i: usize) -> i32 {
    return xs[i] + 1
}

fn parenthesized(xs: [i32?], i: usize) -> i32 {
    return (xs[i]) * 2
}

fn nested(xs: [[i32?]], i: usize) -> i32 {
    return xs[i][i] + 1
}

fn kept(xs: [i32?], i: usize) -> i32? {
    return xs[i]
}

fn coalesced(xs: [i32?], i: usize) -> i32 {
    return (xs[i] ?? 0) + 1
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only --cmax-errors=0 %s 2>&1 || true; } | %FileCheck %s --implicit-check-not='SC066E'
// CHECK: subscript_element_value_read.k:6:12: error [SC265E]: 'xs[i]' is nullable and no check narrows it: it goes through a subscript
// CHECK: subscript_element_value_read.k:10:13: error [SC265E]: 'xs[i]' is nullable and no check narrows it: it goes through a subscript
// CHECK: subscript_element_value_read.k:14:12: error [SC265E]: 'xs[i][i]' is nullable and no check narrows it: it goes through a subscript
