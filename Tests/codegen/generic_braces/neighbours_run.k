// Braces in a generic body beside the cases a specialization makes hard: the
// fields in the same order everywhere, in another order with no constructor and
// no field left unset, a field left out whose place alone differs, a layout
// kept as declared, and braces on the specialization outside a generic body. A
// value that leaves is fine where every declaration keeps a field unset, where
// the braces are what the function returns, and where the order written has it
// run ahead of them. All of them are controls: none depends on matching values
// to fields by name.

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

struct <T> Same {
    var a: i32 = 0
    var b: i32 = 0
    fn Same(self, n: i32) { }
}

struct <T> Same<*T> {
    var a: i32 = 0
    var b: i32 = 0
    fn Same(self, n: i32) { }
}

struct <T> Plain { var a: i32 = 0; var b: i32 = 0 }
struct <T> Plain<*T> { var b: i32 = 0; var a: i32 = 0 }

struct <T> Swap {
    var a: i32 = 0
    var b: i32 = 7
    var c: i32 = 8
    fn Swap(self, n: i32) { }
}

struct <T> Swap<*T> {
    var a: i32 = 0
    var c: i32 = 8
    var b: i32 = 7
    fn Swap(self, n: i32) { }
}

struct <T> Kept {
    var a: u8  = 0
    var b: u64 = 0
    var p: T?  = null
    fn Kept(self, n: i32) { }
}

@layout(declared)
struct <> Kept<bool> {
    var a: u8   = 0
    var b: u64  = 0
    var p: bool = false
    fn Kept(self, n: i32) { }
}

fn <T> same(t: T) -> Same<T> {
    return Same<T> { a: 1, b: 2 }
}

fn <T> plain(t: T) -> Plain<T> {
    return Plain<T> { a: 1, b: 2 }
}

fn <T> left_out(t: T) -> Swap<T> {
    return Swap<T> { a: 1 }
}

fn <T> kept(t: T) -> Kept<T> {
    return Kept<T> { a: 1, b: 2 }
}

// only the primary has a constructor, and only it serves an instance
struct <T> Own {
    var a: i32 = 0
    var b: i32 = 0
    fn Own(self, n: i32) { }
}

struct <T> Own<*T> { var a: i32 = 0; var b: i32 = 0 }

fn <T> early(t: T, n: i32) -> i32 {
    var f = Own<T> { a: try may(n) catch => return 77, b: 2 }
    return f.a * 10 + f.b
}

fn <T> looped(t: T) -> i32 {
    var s: i32 = 0
    for var i: i32 = 0; i < 4; ++i {
        var f = Own<T> { a: try may(1 - i) catch => break, b: 2 }
        s += f.a * 10 + f.b
    }

    return s
}

fn <T> up(t: T, n: i32) panic -> i32 {
    var f = Own<T> { a: may(n), b: 2 }
    return f.a * 10 + f.b
}

class Buf {
    var n: i32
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

struct <T> View {
    var p: *const i32
    var b: i32        = 0
    fn View(self, q: *const i32) {
        self.p = q
    }
}

struct <T> View<*T> { var p: *const i32; var b: i32 = 0 }

fn <T> show(const f: View<T>) {
    println(f"use {*f.p} {f.b}")
}

fn <T> view(t: T) {
    show<T>(View<T> { p: Buf(7).view(), b: 3 })
}

// every declaration has the field that may stay unset, or none has
struct <T> All { var a: i32 = 0; var p: *i32 }
struct <T> All<*T> { var a: i32 = 0; var p: *i32 }

fn <T> all(t: T, q: *i32, n: i32) -> i32 {
    var f = All<T> { a: try may(n) catch => return 77, p: q }
    return f.a
}

fn <T> none(t: T, n: i32) -> i32 {
    var f = Plain<T> { a: try may(n) catch => return 77, b: 2 }
    return f.a * 10 + f.b
}

// one declaration has it
struct <T> Some { var a: i32 = 1; var k: i32 = 2 }
struct <T> Some<*T> { var p: *i32; var a: i32 = 1; var k: i32 = 2 }

fn <T> direct(t: T, n: i32) -> Some<T> {
    return Some<T> { a: 3, k: try may(n) catch => return Some<T> { a: 100, k: 100 } }
}

fn <T> maybe(t: T, n: i32) -> Some<T>? {
    return Some<T> { a: 3, k: try may(n) catch => return Some<T> { a: 100, k: 100 } }
}

fn <T> arm(t: T, n: i32) -> Some<T> {
    return if n < 5 => Some<T> { a: 3, k: try may(n) catch => return Some<T> { a: 100, k: 100 } }
           else => Some<T> { a: 0 }
}

fn say(n: i32) -> i32 {
    println(f"say {n}")
    return n
}

fn <T> written(t: T, n: i32) -> Some<T> {
    var x = Some<T> { k: ({ if n < 0 { return Some<T> { a: 100, k: 100 } } say(n) }), a: say(3) }
    x.a = 50
    return x
}

fn <T> stays(t: T, n: i32) -> i32 {
    var x = Some<T> { a: try may(n) catch => 9, k: 3 }
    return x.a * 10 + x.k
}

fn main() -> i32 {
    var x: i32 = 5
    var s      = same(&x)
    println(f"same {s.a} {s.b}")
    var p = plain(&x)
    println(f"plain {p.a} {p.b}")
    var l = left_out(&x)
    println(f"left out {l.a} {l.b} {l.c}")
    var k = kept(true)
    println(f"kept {k.a} {k.b}")
    var c = Swap<*i32> { a: 1, b: 2, c: 3 }
    println(f"concrete {c.a} {c.b} {c.c}")
    println(f"early {early(x, 1)} {early(x, -1)}")
    println(f"looped {looped(x)}")
    println(f"up {try up(x, 1) catch => 0} {try up(x, -1) catch => 88}")
    view(5)
    println(f"all {all(x, &x, 4)} {all(&x, &x, -1)}")
    println(f"none {none(x, 4)} {none(&x, -1)}")
    var d = direct(x, -1)
    println(f"direct {d.a} {d.k}")
    var m? = maybe(x, -1)
    if m != null {
        println(f"maybe {m.a} {m.k}")
    }

    var r = arm(x, -1)
    println(f"arm {r.a} {r.k}")
    var w = written(x, -1)
    println(f"written {w.a} {w.k}")
    var v = written(x, 4)
    println(f"written {v.a} {v.k}")
    println(f"stays {stays(x, 4)} {stays(x, -1)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: same 1 2
// CHECK-NEXT: plain 1 2
// CHECK-NEXT: left out 1 7 8
// CHECK-NEXT: kept 1 2
// CHECK-NEXT: concrete 1 2 3
// CHECK-NEXT: early 12 77
// CHECK-NEXT: looped 14
// CHECK-NEXT: up 12 88
// CHECK-NEXT: use 7 3
// CHECK-NEXT: drop 7
// CHECK-NEXT: all 4 77
// CHECK-NEXT: none 42 77
// CHECK-NEXT: direct 100 100
// CHECK-NEXT: maybe 100 100
// CHECK-NEXT: arm 100 100
// CHECK-NEXT: written 100 100
// CHECK-NEXT: say 4
// CHECK-NEXT: say 3
// CHECK-NEXT: written 50 4
// CHECK-NEXT: stays 43 93
