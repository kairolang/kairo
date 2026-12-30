// A value in braces of a generic body may leave the function or the loop the
// braces stand in, whichever declaration of the record serves the instance. The
// statement around the braces is left, not the initializer alone. A temporary
// in a value lives to the end of that statement. A value moved from a local
// beside one that leaves is moved once and its destructor runs once, where the
// function is left before the record is built and where it is not.

import std::io::println

struct Bad {
    fn op panic (const self) -> string {
        return "bad"
    }
}

fn may(n: i32) panic(Bad) -> i32 {
    if n < 0 {
        panic Bad { }
    }

    return n
}

// the partial specialization keeps a field unset
struct <T> P { var a: i32 = 1; var k: i32 = 2 }
struct <T> P<*T> { var p: *i32; var a: i32 = 1; var k: i32 = 2 }

// the partial specialization has the constructor, and another order
struct <T> F { var a: i32 = 0; var b: i32 = 0 }

struct <T> F<*T> {
    var b: i32 = 0
    var a: i32 = 0
    fn F(self, n: i32) { }
}

fn <T> returned(t: T, q: i32) -> P<T> {
    var x = P<T> { a: 3, k: ({ if q > 7 { return P<T> { a: 100, k: 100 } } q }) }
    x.a = 50
    return x
}

// the function returns no record: the value leaves with a number
fn <T> number(t: T, q: i32) -> i32 {
    var x = F<T> { a: 3, b: ({ if q > 7 { return 100 } q }) }
    return x.a * 10 + x.b
}

fn <T> looped(t: T) -> i32 {
    var s = 0
    for i in 0..6 {
        var x = F<T> { a: 1, b: ({ if i == 2 { continue } if i == 5 { break } i }) }
        s += x.a * 10 + x.b
    }

    return s
}

fn <T> caught(t: T, n: i32) -> i32 {
    var x = F<T> { a: try may(n) catch => return 77, b: 2 }
    return x.a * 10 + x.b
}

fn <T> passed_up(t: T, n: i32) panic -> i32 {
    var x = F<T> { a: may(n), b: 2 }
    return x.a * 10 + x.b
}

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
        self.n = -1
    }

    @move fn Buf(self, other: Self) = default

    fn view(const self) -> *const i32 {
        return &self.n
    }
}

struct <T> View { var p: *const i32; var b: i32 = 0 }

struct <T> View<*T> {
    var b: i32        = 0
    var p: *const i32
    fn View(self, q: *const i32) {
        self.p = q
    }
}

fn <T> show(const f: View<T>) {
    println(f"use {*f.p} {f.b}")
}

fn <T> borrowed(t: T, n: i32) {
    show<T>(View<T> { p: Buf(n).view(), b: 3 })
    println("after")
}

struct <T> Own { var m: Buf = Buf(0); var k: i32 = 0 }

struct <T> Own<*T> {
    var k: i32 = 0
    var m: Buf = Buf(0)
    fn Own(self, n: i32) { }
}

fn <T> moved(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var x = Own<T> { m: b, k: ({ if q > 7 { return 0 } q }) }
    println(f"own {x.m.n} {x.k}")
    return 1
}

fn main() -> i32 {
    var x: i32 = 5
    var s      = returned(1, 5)
    var r      = returned(1, 9)
    println(f"returned {s.a} {s.k} / {r.a} {r.k}")
    println(
        f"number {number(1, 5)} {number(1, 9)} / {number(&x, 5)} {number(&x, 9)}",
    )

    println(f"looped {looped(1)} {looped(&x)}")
    println(
        f"caught {caught(1, 4)} {caught(1, -1)} / {caught(&x, 4)} {caught(&x, -1)}",
    )

    println(
        f"up {try passed_up(1, 4) catch => 0} {try passed_up(1, -1) catch => 88}",
    )

    println(
        f"up {try passed_up(&x, 4) catch => 0} {try passed_up(&x, -1) catch => 88}",
    )

    borrowed(1, 7)
    borrowed(&x, 8)
    moved(1, 5)
    moved(&x, 6)
    println("leaves")
    moved(1, 9)
    println("leaves")
    moved(&x, 9)
    println("done")
    return 0
}

// OUT: returned 50 5 / 100 100
// OUT-NEXT: number 35 100 / 35 100
// OUT-NEXT: looped 48 48
// OUT-NEXT: caught 42 77 / 42 77
// OUT-NEXT: up 42 88
// OUT-NEXT: up 42 88
// OUT-NEXT: use 7 3
// OUT-NEXT: drop 7
// OUT-NEXT: after
// OUT-NEXT: use 8 3
// OUT-NEXT: drop 8
// OUT-NEXT: after
// OUT-NEXT: own 5 5
// OUT-NEXT: drop 5
// OUT-NEXT: own 6 6
// OUT-NEXT: drop 6
// OUT-NEXT: leaves
// OUT-NEXT: drop 9
// OUT-NEXT: leaves
// OUT-NEXT: drop 9
// OUT-NEXT: done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
