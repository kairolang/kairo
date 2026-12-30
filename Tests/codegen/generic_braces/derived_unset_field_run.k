// A class that declares no constructor, derives a base and keeps a field
// unset is built from braces that name its own fields: the base takes its
// default, one that keeps a field unset itself included. In a generic body the
// same braces build a generic class, whose specialization declares the fields
// in another order.

import std::io::println

class B { pub var x: i32 = 4 }
class U { pub var y: i32 = 6; pub var q: *i32 }

class D derives B { pub var p: *i32; pub var k: i32 = 1 }
class E derives U { pub var p: *i32; pub var k: i32 = 1 }

class <T> G derives B { pub var p: *i32; pub var k: i32 = 1 }
class <T> G<*T> derives B { pub var k: i32 = 2; pub var p: *i32 }

fn <T> build(t: T, q: *i32) -> G<T> {
    return G<T> { p: q, k: 8 }
}

fn main() -> i32 {
    var i: i32 = 5
    var d      = D { p: &i, k: 7 }
    println(f"derived {*d.p} {d.k} {d.x}")
    var e = E { p: &i, k: 7 }
    println(f"unset base {*e.p} {e.k} {e.y}")
    var g = build(i, &i)
    println(f"primary {*g.p} {g.k} {g.x}")
    var h = build(&i, &i)
    println(f"partial {*h.p} {h.k} {h.x}")
    return 0
}

// OUT: derived 5 7 4
// OUT-NEXT: unset base 5 7 6
// OUT-NEXT: primary 5 8 4
// OUT-NEXT: partial 5 8 4

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
