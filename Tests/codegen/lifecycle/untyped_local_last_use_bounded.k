// In a `<T>` body, `T(v)` with no bound that promises a constructor has no
// type until the instance, and neither has the local it initializes. Its
// last use by value moves at an instance that cannot copy it; the local is
// a generic one, so its moved-from object is still destroyed. At an
// instance that can copy it, the transfer stays a copy, and a returned local
// is left to the backend's own move.

import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

var copies: i32 = 0

class Cp {
    pub var v: i32 = 0
    fn Cp(self, v: i32) { self.v = v }
    @copy fn Cp(self, const other: Self) {
        self.v = other.v
        copies += 1
    }
}

fn plain(x: M) { var y = x }

fn <U> gen(x: U) { var y = x }

fn <T> to_generic(v: i32) {
    var t = T(v)
    gen(t)
}

fn <T> to_plain(v: i32) {
    var t = T(v)
    plain(t)
}

fn <T> in_loop(n: i32) {
    for var i = 0; i < n; ++i {
        var t = T(i)
        plain(t)
    }
}

fn <T> made(v: i32) -> T {
    var t = T(v)
    return t
}

fn main() -> i32 {
    to_generic<M>(1)
    println("--")
    to_plain<M>(2)
    println("--")
    in_loop<M>(2)
    println("--")
    to_generic<i32>(3)
    to_generic<Cp>(4)
    println(f"passed copies {copies}")
    copies = 0
    var c = made<Cp>(5)
    println(f"made {c.v} copies {copies}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines

// CHECK:      dtor 1
// CHECK-NEXT: dtor 1
// CHECK-NEXT: dtor 1
// CHECK-NEXT: --
// CHECK-NEXT: dtor 2
// CHECK-NEXT: dtor 2
// CHECK-NEXT: --
// CHECK-NEXT: dtor 0
// CHECK-NEXT: dtor 0
// CHECK-NEXT: dtor 1
// CHECK-NEXT: dtor 1
// CHECK-NEXT: --
// CHECK-NEXT: passed copies 2
// CHECK-NEXT: made 5 copies 0
