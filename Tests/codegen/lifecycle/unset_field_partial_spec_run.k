// A generic body that builds `F<T>` serves every instance, whichever
// declaration serves it. Here the primary builds from nothing as usual and
// a partial specialization keeps a safe pointer field unset, so at `F<*i32>`
// that class has no default and no aggregate form. Braces that name every
// field, braces that leave the unset field out, and a local with no
// initializer each build both instances in the generic body. Each runs once
// every part is set before it is read.

import std::io::println

struct <T> F { var a: i32; var b: i32; var p: T }
struct <T> F<*T> { var b: i32; var a: i32; var p: *T }

fn <T> full(q: T) -> F<T> {
    return F<T> { a: 1, b: 2, p: q }
}

fn <T> part(q: T) -> F<T> {
    var f = F<T> { a: 3, b: 4 }
    f.p = q
    return f
}

fn <T> bare(q: T) -> F<T> {
    var f: F<T>
    f.a = 5
    f.b = 6
    f.p = q
    return f
}

fn main() -> i32 {
    var x: i32 = 40
    var f1 = full(&x)
    var f2 = part(&x)
    var f3 = bare(&x)
    var g1 = full(7)
    var g2 = part(8)
    var g3 = bare(9)
    println(f"ptr {f1.a} {f1.b} {*f1.p} {f2.a} {f2.b} {*f2.p} {f3.a} {f3.b} {*f3.p}")
    println(f"val {g1.a} {g1.b} {g1.p} {g2.a} {g2.b} {g2.p} {g3.a} {g3.b} {g3.p}")
    return 0
}

// OUT: ptr 1 2 40 3 4 40 5 6 40
// OUT-NEXT: val 1 2 7 3 4 8 5 6 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
