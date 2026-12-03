// A fixed array whose element is a type parameter (`[T; 4]` in a generic
// function) has its slice view's members and operators, as a concrete
// array does: `size()` and `is_empty()` are the extent, usable as an array
// length, a member runs on a view over the array's own storage, and `==`,
// `!=` (from the view's `op ==`) and `in` compare elements, never the
// arrays' addresses. An array argument views as a member's `[const T;]`
// parameter.

import std::io

fn <T> count(const a: [T; 4]) -> usize {
    return a.size()
}

fn <T> empty(const a: [T; 4]) -> bool {
    return a.is_empty()
}

fn <T> lengths(const a: [T; 4]) -> usize {
    var b: [u8; a.size()] = [0, 0, 0, 0]
    return b.size()
}

fn <T> has_first(const a: [T; 4]) -> bool {
    return a.first() != &null
}

fn <T> flip(@inout a: [T; 4]) {
    a.reverse()
}

fn <T impl Eq> same(const a: [T; 4], const b: [T; 4]) -> bool {
    return a == b
}

fn <T impl Eq> differ(const a: [T; 4], const b: [T; 4]) -> bool {
    return a != b
}

fn <T impl Eq> prefix(const a: [T; 4], const b: [T; 2]) -> bool {
    return a.starts_with(b)
}

fn <T impl Eq> has(const a: [T; 4], const v: T) -> bool {
    return v in a
}

fn main() {
    var x: [i32; 4] = [1, 2, 3, 4]
    var y: [i32; 4] = [1, 2, 3, 4]
    var z: [i32; 4] = [1, 2, 3, 5]
    io::println(f"size {count(x)} {empty(x)} {lengths(x)} {has_first(x)}")
    io::println(f"eq {same(x, y)} {same(x, z)} {differ(x, y)} {differ(x, z)}")
    io::println(f"in {has(x, 3)} {has(x, 9)}")
    var p: [i32; 2] = [1, 2]
    var q: [i32; 2] = [2, 1]
    io::println(f"prefix {prefix(x, p)} {prefix(x, q)}")
    flip(&x)
    io::println(f"flip {x[0]} {x[3]}")
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// CHECK:      size 4 false 4 true
// CHECK-NEXT: eq true false false true
// CHECK-NEXT: in true false
// CHECK-NEXT: prefix true false
// CHECK-NEXT: flip 4 1
