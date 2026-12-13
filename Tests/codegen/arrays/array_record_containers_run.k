// A fixed array as a container's element: a list of arrays built from a
// literal is indexed, written, iterated by pointer, popped, sized and
// addressed; a map's array values are inserted from a literal and read;
// a slice views a raw array of arrays and a list's storage alike.

import std::io

fn total(v: [[i32; 2];]) -> i32 {
    var s = 0
    for var *e in v { s += (*e)[0] * (*e)[1] }
    return s
}

fn main() -> i32 {
    var v: [[i32; 2]] = [[1, 2], [3, 4], [5, 6]]
    v[1][0] = 7
    var s = 0
    for var *e in v { s += (*e)[1] }
    var pv: *[i32; 2] = &v[0]
    (*pv)[1] = 8
    io::println(f"list {v.size()} {v[0][1]} {v[1][0]} {s}")
    var last? = v.pop()
    if last? { io::println(f"pop {last[0]} {last[1]} left {v.size()}") }
    var m: {i32: [i32; 2]} = {1: [1, 2], 2: [3, 4]}
    if 2 in m { io::println(f"map {m.size()} {m[2][1]} {m[1][0]}") }
    var g: [[i32; 2]; 3] = [[1, 2], [3, 4], [5, 6]]
    var sl: [[i32; 2];] = g
    io::println(f"slice {sl.size()} {sl[2][1]} {total(g)} {total(v)}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      list 3 8 7 12
// CHECK-NEXT: pop 5 6 left 2
// CHECK-NEXT: map 2 4 1
// CHECK-NEXT: slice 3 6 44 36
