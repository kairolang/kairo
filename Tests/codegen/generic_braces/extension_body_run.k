// Braces in a method of a generic extension give each field the value written
// for its name, at an instance a specialization serves too: its fields
// declared in another order, and declared in the same order but stored in
// another one.

import std::io::println

struct <T> F {
    var a: i32 = 0
    var b: i32 = 0
    fn F(self, n: i32) { }
}

struct <T> F<*T> {
    var b: i32 = 0
    var a: i32 = 0
    fn F(self, n: i32) { }
}

// sized by T: stored as declared
struct <T> Stored {
    var a: u8  = 0
    var b: u64 = 0
    var c: u8  = 0
    var t: T?  = null
    fn Stored(self, n: i32) { }
}

// nothing in it is sized by a parameter, so it may be stored widest first
struct <> Stored<*bool> {
    var a: u8     = 0
    var b: u64    = 0
    var c: u8     = 0
    var t: *bool? = null
    fn Stored(self, n: i32) { }
}

class <T> Box {
    pub var t: T
    fn Box(self, t: T) {
        self.t = t
    }
}

extend <T> F<T> {
    fn again(const self) -> F<T> {
        return F<T> { a: self.a + 1, b: self.b + 1 }
    }
}

extend <T> Box<T> {
    fn declared(const self) -> F<T> {
        return F<T> { a: 1, b: 2 }
    }

    fn stored(const self) -> Stored<T> {
        return Stored<T> { a: 1, b: 2, c: 3 }
    }
}

fn main() -> i32 {
    var x: i32 = 5
    var y      = true
    var i      = Box<i32>(x)
    var p      = Box<*i32>(&x)
    var b      = Box<*bool>(&y)
    println(
        f"primary {i.declared().a} {i.declared().b} {i.stored().a} {i.stored().b} {i.stored().c}",
    )

    println(f"partial {p.declared().a} {p.declared().b}")
    println(f"full {b.stored().a} {b.stored().b} {b.stored().c}")
    println(f"again {i.declared().again().a} {i.declared().again().b}")
    println(f"again {p.declared().again().a} {p.declared().again().b}")
    return 0
}

// OUT: primary 1 2 1 2 3
// OUT-NEXT: partial 1 2
// OUT-NEXT: full 1 2 3
// OUT-NEXT: again 2 3
// OUT-NEXT: again 2 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
