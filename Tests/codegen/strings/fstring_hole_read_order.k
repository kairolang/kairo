// The holes of an f-string are evaluated left to right: a hole that reads
// state another hole's call changes later sees the value from before the
// call. Globals, a field and a pointee read through a pointer, and a local
// a call writes through its address.

import std::io::*

var G: i32 = 0

class Box {
    pub var n: i32 = 0
}

fn bump() -> i32 {
    G += 1
    return G
}

fn poke(b: *Box) -> i32 {
    b->n += 10
    return b->n
}

fn set(p: *i32) -> i32 {
    *p = 7
    return 0
}

fn main() -> i32 {
    println(f"{G}{bump()}{G}{bump()}{G}")
    G = 0
    println(f"[{G:>3}|{bump()}|{G:>3}]")
    G = 5
    println(f"{G + 1} {bump()} {G * 2}")

    var b  = Box()
    var *p = &b
    println(f"{p->n} {poke(p)} {p->n}")

    var x  = 1
    var *q = &x
    println(f"{*q} {set(q)} {*q} {x}")

    // No effect after them: read where they are.
    println(f"{G}{x}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      01122
// CHECK-NEXT: [  0|1|  1]
// CHECK-NEXT: 6 6 12
// CHECK-NEXT: 0 10 10
// CHECK-NEXT: 1 0 7 7
// CHECK-NEXT: 67
