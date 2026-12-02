// A local a generic body cannot type (`T(v)` with no constructor bound, a
// member call on an instance-typed receiver) moves at its last use by value
// at an instance that cannot copy it, and copies at every other. The local
// is a generic one, so its moved-from object is still destroyed.

import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

class W {
    pub var n: i32
    pub fn W(self, n: i32) { self.n = n }
    pub fn take(self) -> M { return M(self.n + 100) }
}

fn plain(x: M) { var y = x }

fn <U> gen(x: U) { var y = x }

fn <T: type> duck_gen(v: i32) {
    var t = T(v)
    gen(t)
}

fn <T: type> duck_plain(v: i32) {
    var t = T(v)
    plain(t)
}

fn <T: type> duck_init(v: i32) {
    var t = T(v)
    var y = t
}

// Three runs: the call's result is built in a temporary and moved into `z`
// (a duck call's no-panic check), then `z` moves into `plain`.
fn <T: type> duck_member(n: i32) {
    var w = T(n)
    var z = w.take()
    plain(z)
}

// Read again after the call: a copy, at an instance that can copy.
fn <T: type> duck_read_after(v: i32) -> T {
    var t = T(v)
    gen(t)
    return t
}

fn main() -> i32 {
    duck_gen<M>(1)
    println("--")
    duck_plain<M>(2)
    println("--")
    duck_init<M>(3)
    println("--")
    duck_member<W>(4)
    println("--")
    duck_gen<i32>(7)
    println(f"read after {duck_read_after<i32>(8)}")
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines

// CHECK:      dtor 1
// CHECK-NEXT: dtor 1
// CHECK-NEXT: dtor 1
// CHECK-NEXT: --
// CHECK-NEXT: dtor 2
// CHECK-NEXT: dtor 2
// CHECK-NEXT: --
// CHECK-NEXT: dtor 3
// CHECK-NEXT: dtor 3
// CHECK-NEXT: --
// CHECK-NEXT: dtor 104
// CHECK-NEXT: dtor 104
// CHECK-NEXT: dtor 104
// CHECK-NEXT: --
// CHECK-NEXT: read after 8
