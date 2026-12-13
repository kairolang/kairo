// A tuple is Eq and Hash exactly where every element is, and an error names
// the first element that is not: its ==, x in a vector of it, a set of it
// and a map keyed by it. A tuple longer than 16 compares like any other.

struct S {
    var a: i32 = 0
}

fn main() -> i32 {
    var a = (S{}, 1)
    var b = (S{}, 1)
    if a == b || a != b {
        return 1
    }

    var v: [(S, i32)] = []
    if (S{}, 1) in v {
        return 2
    }

    var f: {(f64, i32)}       = {}
    var m: {(i32, (S, i32)): i32} = {}
    var big = (1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15, 16, 17)
    if big != big {
        return 3
    }

    return 0
}

// --- lit wiring ---
// RUN: { %kairo --type-check-only %s 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
// CHECK: tuple_element_no_eq.k:12:8: error [SC162E]: '(S, i32)' does not conform to 'Eq': element 0, 'S', does not conform to 'Eq'
// CHECK: tuple_element_no_eq.k:12:18: error [SC162E]: '(S, i32)' does not conform to 'Eq': element 0, 'S', does not conform to 'Eq'
// CHECK: tuple_element_no_eq.k:17:8: error [SC162E]: '(S, i32)' does not conform to 'Eq': element 0, 'S', does not conform to 'Eq'
// CHECK: tuple_element_no_eq.k:21:12: error [SC162E]: '(f64, i32)' does not conform to 'Hash': element 0, 'f64', does not conform to 'Hash'
// CHECK: tuple_element_no_eq.k:22:12: error [SC162E]: '(i32, (S, i32))' does not conform to 'Hash': element 1, '(S, i32)', does not conform to
