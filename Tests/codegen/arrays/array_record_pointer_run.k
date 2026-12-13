// A pointer to a fixed array is one type wherever it is spelled: a list
// of them holds the addresses of raw local arrays and of a generic field,
// a local and a struct field hold one, a function takes and returns one,
// and a loop binds each row of a raw array of arrays by pointer.

import std::io

struct <T> Box { var x: T }
struct Ref { var p: *[i32; 2] }

fn bump(p: *[i32; 2]) -> *[i32; 2] {
    (*p)[0] += 10
    return p
}

fn main() -> i32 {
    var a: [i32; 2] = [1, 2]
    var b: [i32; 2] = [3, 4]
    var bx = Box<[i32; 2]> { x: [5, 6] }
    var ps: [*[i32; 2]]
    ps.push(&a)
    ps.push(&b)
    ps.push(&bx.x)
    (*ps[1])[1] = 40
    io::println(f"ptrs {ps.size()} {(*ps[0])[0]} {b[1]} {(*ps[2])[1]}")
    var r = Ref { p: &a }
    var *q = bump(r.p)
    io::println(f"ref {a[0]} {(*q)[1]}")
    var g: [[i32; 2]; 3] = [[1, 2], [3, 4], [5, 6]]
    var s = 0
    for var *row in g { s += (*row)[1] }
    var c: *[i32; 2] = &g[2]
    c = &g[1]
    io::println(f"rows {s} {(*c)[0]}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      ptrs 3 1 40 6
// CHECK-NEXT: ref 11 2
// CHECK-NEXT: rows 12 3
