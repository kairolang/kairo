// Braces in a generic body against a partial specialization whose fields are
// not only in another order. A field the braces leave out takes the default
// of the declaration that serves the instance, a field only that one has takes
// its own, an array field takes an element each, a zero-sized field takes no
// room, and the values run in the order written.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

struct Tag { }

struct <T> F {
    var a:    i32     = 10
    var arr:  [u8; 3] = [0, 0, 0]
    var tag:  Tag     = Tag { }
    var name: string  = "primary"
    var b:    i32     = 20
    fn F(self, n: i32) {
        self.a = -1
    }
}

struct <T> F<*T> {
    var b:     i32     = 40
    var extra: i32     = 7
    var name:  string  = "partial"
    var tag:   Tag     = Tag { }
    var arr:   [u8; 3] = [0, 0, 0]
    var a:     i32     = 30
    fn F(self, n: i32) {
        self.a = -1
    }
}

fn <T> all(p: T) -> F<T> {
    return F<T> { b: step(1), tag: Tag { }, arr: [step(2) as u8, 5, 6], a: step(3), name: "given" }
}

fn <T> some(p: T) -> F<T> {
    return F<T> { a: 3 }
}

fn <T> none(p: T) -> F<T> {
    return F<T> { }
}

fn main() -> i32 {
    var x: i32 = 5

    var g = all(x)
    println(
        f"primary {seq} {g.a} {g.b} {g.arr[0]} {g.arr[1]} {g.arr[2]} {g.name}",
    )

    seq = 0
    var h = all(&x)
    println(
        f"partial {seq} {h.a} {h.b} {h.arr[0]} {h.arr[1]} {h.arr[2]} {h.name} {h.extra}",
    )

    var i = some(x)
    println(f"some primary {i.a} {i.b} {i.name}")
    var j = some(&x)
    println(f"some partial {j.a} {j.b} {j.name} {j.extra}")

    var k = none(x)
    println(f"none primary {k.a} {k.b} {k.name}")
    var l = none(&x)
    println(f"none partial {l.a} {l.b} {l.name} {l.extra}")
    return 0
}

// OUT: primary 123 3 1 2 5 6 given
// OUT-NEXT: partial 123 3 1 2 5 6 given 7
// OUT-NEXT: some primary 3 20 primary
// OUT-NEXT: some partial 3 40 partial 7
// OUT-NEXT: none primary 10 20 primary
// OUT-NEXT: none partial 30 40 partial 7

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
