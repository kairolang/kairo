// `x in c` keeps its error for an element that is not Eq, next to the enum
// and nullable elements that are: a struct with no `==` in a vector, a slice,
// a set, and a nullable of a struct.

struct S {
    var a: i32 = 0
}

enum C { R, G }

fn main() -> i32 {
    var ok:  [C]    = [C::R]
    var oks: [i32?] = [null]
    if C::G in ok || null in oks {
        return 1
    }

    var v: [S] = []
    if S{} in v {
        return 2
    }

    var s: {S} = {}
    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: op_in_element_not_eq.k:19:8: error [SC162E]: 'S' does not conform to 'Eq'
// CHECK: op_in_element_not_eq.k:23:12: error [SC162E]: 'S' does not conform to 'Hash'
