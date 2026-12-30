// An initializer of a generic type in a generic body runs its fields in the
// order written in every instance, the ones a specialization serves included:
// the specialization stores its fields in an order of its own, which is the
// order a braced initializer builds them in.
//
// Every field has a default, so the instance is built by a braced
// initializer. `seq` records the order the values run in.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

// Sized by T: stored as declared.
struct <T> F { var a: u8 = 0; var b: u64 = 0; var c: u8 = 0; var p: [T; 2] }

// Sized by no parameter, and still a generic record: stored as declared.
struct <T> F<*T> { var a: u8 = 0; var b: u64 = 0; var c: u8 = 0 }

// Stored b, a, c.
struct <> F<bool> { var a: u8 = 0; var b: u64 = 0; var c: u8 = 0 }

fn <T> build(p: T) -> F<T> {
    return F<T> { a: step(1) as u8, b: step(2) as u64, c: step(3) as u8 }
}

fn main() -> i32 {
    var x: i32 = 5
    var f      = build(true)
    println(f"full {seq} {f.a} {f.b} {f.c} size {sizeof F<bool>}")
    seq = 0
    var g = build(&x)
    println(f"partial {seq} {g.a} {g.b} {g.c} size {sizeof F<*i32>}")
    seq = 0
    var h = F<*i32> { a: step(1) as u8, b: step(2) as u64, c: step(3) as u8 }
    println(f"concrete {seq} {h.a} {h.b} {h.c}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// OUT: full 123 1 2 3 size 16
// OUT-NEXT: partial 123 1 2 3 size 24
// OUT-NEXT: concrete 123 1 2 3
