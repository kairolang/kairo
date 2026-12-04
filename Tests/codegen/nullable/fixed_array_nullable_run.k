// A nullable fixed array `[T; N]?` is built from a list literal wherever
// one converts to it: a return, a local's initializer, an assignment, a
// global's initializer, and a nested array. A present value reads as the
// array; a copy of the nullable copies the elements, so assigning the
// original afterwards leaves the copy alone.

import std::io

var g: [i32; 3]? = [7, 8, 9]

fn pick(b: bool) -> [i32; 3]? {
    if b {
        return [1, 2, 3]
    }

    return null
}

fn sum(const xs: [i32; 3]) -> i32 {
    return xs[0] + xs[1] + xs[2]
}

fn main() {
    var a? = pick(true)
    var n? = pick(false)
    if a? {
        io::println(f"a {a[0]} {a[1]} {a[2]} {sum(a)}")
    }

    io::println(f"n {n == null}")
    var c: [i32; 3]? = [4, 5, 6]
    var d?           = c
    c = [10, 20, 30]
    if c? && d? {
        io::println(f"c {c[0]} d {d[0]}")
    }

    var m: [[i32; 2]; 2]? = [[1, 2], [3, 4]]
    if m? {
        io::println(f"m {m[1][0]}")
    }

    if g? {
        io::println(f"g {g[2]}")
    }
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK: a 1 2 3 6
// CHECK-NEXT: n true
// CHECK-NEXT: c 10 d 4
// CHECK-NEXT: m 3
// CHECK-NEXT: g 9
