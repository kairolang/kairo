// `&a` / `&v` for an `@inout x: [T;]` parameter passes a view of the
// caller's array or vector: element writes reach the caller, a new view
// bound to `x` stays in the call, and a vector keeps its length. An
// overload taking the array itself still wins, and a field and a call
// through a function type bind the same view.
import std::io::println

fn fill(@inout buf: [u8;]) -> usize {
    buf[0]              = 7
    buf[buf.size() - 1] = 9
    var other: [u8; 1] = [42]
    buf = other
    return buf.size()
}

fn pick(@inout a: [u8; 4]) -> i32 {
    return 1
}

fn pick(@inout s: [u8;]) -> i32 {
    return 2
}

fn zero(@inout s: [u8;]) {
    s[0] = 0
}

class Holder {
    pub var arr: [u8; 3] = [9, 9, 9]
    pub var v:   [u8]    = [8, 8]
}

fn main() -> i32 {
    var arr: [u8; 4] = [0, 1, 2, 3]
    var v:   [u8]    = [5, 6, 7]
    var n            = fill(&arr)
    var m            = fill(&v)
    println(f"array {n} {arr[0]} {arr[1]} {arr[3]}")
    println(f"vector {m} {v[0]} {v[1]} {v[2]} {v.size()}")
    var b: [u8; 2] = [1, 2]
    println(f"pick {pick(&arr)} {pick(&b)}")
    var h = Holder()
    zero(&h.arr)
    zero(&h.v)
    var fp: fn(@inout [u8;]) = zero
    var c:  [u8; 2]          = [5, 5]
    fp(&c)
    println(f"fields {h.arr[0]} {h.arr[1]} {h.v[0]} {h.v[1]} {c[0]} {c[1]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      array 1 7 1 9
// CHECK-NEXT: vector 1 7 6 9 3
// CHECK-NEXT: pick 1 2
// CHECK-NEXT: fields 0 9 0 8 0 5
