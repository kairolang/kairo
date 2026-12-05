// A generic slice parameter deduces its element from an argument that
// reaches it through a view: a fixed array as `[T;]` or `[const T;]`, and a
// slice as `[const T;]`. The array stands for the slice of its elements; a
// const array reaches `[const T;]` with T := i32. An overload that takes the
// array itself matches exactly and wins over the view.

import std::io

fn <T> total(s: [const T;], add: fn(T, T) -> T) -> T {
    var t: T = s[0]
    for var i: usize = 1; i < s.size(); ++i {
        t = add(t, s[i])
    }

    return t
}

fn <T> last(s: [const T;]) -> T {
    return s[s.size() - 1]
}

fn <T> count(s: [T;]) -> usize {
    return s.size()
}

fn <T> first(s: [T;]) -> T {
    return s[0]
}

fn <T, eval N: usize> pick(const a: [T; N]) -> usize {
    return N
}

fn <T> pick(s: [const T;]) -> usize {
    return 100 + s.size()
}

fn addf(a: f64, b: f64) -> f64 {
    return a + b
}

fn main() {
    var a: [f64; 4] = [1.5, 2.0, 3.0, 4.0]
    const c: [i32; 3] = [5, 6, 7]
    var v: [u64] = [7, 8]
    var s: [u64;] = v
    io::println(f"sum {total(a, addf)}")
    io::println(f"last {last(a)} {last(c)} {last(s)}")
    io::println(f"count {count(a)} {first(a)}")
    io::println(f"pick {pick(a)} {pick(s)}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      sum 10.5
// CHECK-NEXT: last 4 7 8
// CHECK-NEXT: count 4 1.5
// CHECK-NEXT: pick 4 102
