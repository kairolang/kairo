// A vector argument deduces a generic slice parameter's element through the
// view it converts to, as a concrete `[i32;]` / `[const i32;]` parameter
// takes it: `[T;]` and `[const T;]` from a vector, `[const T;]` from a
// const vector. The view borrows: the vector stays usable after the call,
// and a write through `[T;]` lands in the vector.

import std::io

fn <T> first(s: [T;]) -> T {
    return s[0]
}

fn <T> last(s: [const T;]) -> T {
    return s[s.size() - 1]
}

fn <T> set0(s: [T;], x: T) {
    s[0] = x
}

fn <T> total(s: [const T;], add: fn(T, T) -> T) -> T {
    var t: T = s[0]
    for var i: usize = 1; i < s.size(); ++i {
        t = add(t, s[i])
    }

    return t
}

fn addf(a: f64, b: f64) -> f64 {
    return a + b
}

fn main() {
    var   v:  [i32] = [1, 2, 3]
    var   w:  [f64] = [1.5, 2.5]
    const cv: [u64] = [7, 8, 9]
    io::println(f"first {first(v)} {first(w)}")
    io::println(f"last {last(v)} {last(w)} {last(cv)}")
    io::println(f"total {total(w, addf)}")
    set0(v, 40)
    io::println(f"after {v[0]} {v.size()}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo --type-check-only %s
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      first 1 1.5
// CHECK-NEXT: last 3 2.5 9
// CHECK-NEXT: total 4
// CHECK-NEXT: after 40 3
