// An initializer of a generic type in a generic body (`F<T> { .. }`)
// runs its fields in the order written in every instance, whichever
// declaration serves the instance: the primary, a partial
// specialization that declares the fields in another order, or a full
// specialization. One body serves every instance, so fields written in
// the primary's order are still bound in written order when a
// specialization declares them otherwise. The same initializer at a
// concrete type is the control.
//
// `seq` records the order the field values run in: each call appends
// its digit.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return seq
}

struct <T> F { var a: i32; var b: i32; var p: T }
struct <T> F<*T> { var b: i32; var a: i32; var p: *T }
struct <> F<bool> { var p: bool = false; var b: i32; var a: i32 }

// No specialization: the primary's order is every instance's.
struct <T> G { var a: i32; var b: i32; var p: T }

// In the primary's order.
fn <T> fwd(p: T) -> F<T> {
    return F<T> { a: step(1), b: step(2), p: p }
}

// Out of the primary's order.
fn <T> rev(p: T) -> F<T> {
    return F<T> { b: step(2), a: step(1), p: p }
}

fn <T> plain(p: T) -> G<T> {
    return G<T> { a: step(1), b: step(2), p: p }
}

fn main() -> i32 {
    var x: i32 = 5

    seq = 0
    var f1 = fwd(7)
    println(f"fwd primary {seq} {f1.a} {f1.b}")
    seq = 0
    var f2 = fwd(&x)
    println(f"fwd partial {seq} {f2.a} {f2.b}")
    seq = 0
    var f3 = fwd(true)
    println(f"fwd full {seq} {f3.a} {f3.b}")

    seq = 0
    var r1 = rev(7)
    println(f"rev primary {seq} {r1.a} {r1.b}")
    seq = 0
    var r2 = rev(&x)
    println(f"rev partial {seq} {r2.a} {r2.b}")
    seq = 0
    var r3 = rev(true)
    println(f"rev full {seq} {r3.a} {r3.b}")

    seq = 0
    var g1 = plain(7)
    println(f"plain {seq} {g1.a} {g1.b}")

    seq = 0
    var c1 = F<*i32> { a: step(1), b: step(2), p: &x }
    println(f"concrete partial {seq} {c1.a} {c1.b}")
    seq = 0
    var c2 = F<bool> { a: step(1), b: step(2), p: false }
    println(f"concrete full {seq} {c2.a} {c2.b}")
    return 0
}

// OUT: fwd primary 12 1 12
// OUT-NEXT: fwd partial 12 1 12
// OUT-NEXT: fwd full 12 1 12
// OUT-NEXT: rev primary 21 21 2
// OUT-NEXT: rev partial 21 21 2
// OUT-NEXT: rev full 21 21 2
// OUT-NEXT: plain 12 1 12
// OUT-NEXT: concrete partial 12 1 12
// OUT-NEXT: concrete full 12 1 12

// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe %t.out %t.o2.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe > %t.o2.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.o2.out
