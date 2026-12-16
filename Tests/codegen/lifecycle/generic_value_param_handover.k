// A by-value parameter whose type is the function's own generic parameter
// is the caller's object at a destructive instance, as a plain by-value
// parameter is (moves.mdx, a by-value parameter is the caller's object):
// a body that moves it on leaves nothing to destroy. `M`'s defaulted
// `@move` leaves its source's `v` as it was, so a moved-from object that
// is still destroyed prints its number a second time. Each object prints
// exactly once, for an lvalue and a temporary argument, through a generic
// function, a generic method and a call from a generic body. A parameter
// of a generic class over `T` and a call through a `fn` value print what
// the same call of a plain function prints: `Wrap`'s constructor destroys
// one moved-from `M` of its own, and a `fn` value leaves the argument to
// the caller, which destroys its moved-from temporary. Instances that are
// not destructive (a scalar, a COPY class) keep their by-value parameter.
import std::io::println

class M {
    pub var v: i32
    pub fn M(self, v: i32) { self.v = v }
    @move
    pub fn M(self, other: Self) = default
    fn op finally(self) { println(f"dtor {self.v}") }
}

class C {
    pub var v: i32
    pub fn C(self, v: i32) { self.v = v }
    @copy
    pub fn C(self, const other: Self) { self.v = other.v + 1000 }
    fn op finally(self) { println(f"copy dtor {self.v}") }
}

class <U: type> Wrap {
    pub var m: U
    pub fn Wrap(self, v: i32) { self.m = U(v) }
    @move
    pub fn Wrap(self, other: Self) = default
}

fn plain(x: M) { var y = x }
fn <T> g(x: T) { var y = x }
fn <T> back(x: T) -> T { return x }
fn <T> peek(x: T, n: i32) -> i32 { return n }
fn <U> outer(u: U) { g(u) }
fn wplain(w: Wrap<M>) { var y = w }
fn <T> wrapped(w: Wrap<T>) { var y = w }

class K {
    pub var k: i32 = 0
    pub fn K(self) {}
    pub fn <T> m(self, x: T) { var y = x }
}

fn <U> through(k: *K, u: U) { k->m(u) }

fn main() -> i32 {
    {
        var m = M(1)
        plain(m)
    }
    println("-- plain temporary")
    plain(M(2))
    println("-- generic lvalue")
    {
        var m = M(3)
        g(m)
    }
    println("-- generic temporary")
    g(M(4))
    println("-- returned")
    {
        var r = back(M(5))
    }
    println("-- read only")
    {
        var m = M(6)
        var n = peek(m, 1)
    }
    println("-- method lvalue")
    var k = K()
    {
        var m = M(7)
        k.m(m)
    }
    println("-- method temporary")
    k.m(M(8))
    println("-- from a generic body")
    outer(M(9))
    through(&k, M(10))
    println("-- generic class over T")
    wplain(Wrap<M>(12))
    wrapped(Wrap<M>(15))
    println("-- fn value")
    var pf: fn(M) = plain
    pf(M(11))
    var f: fn(M) = g<M>
    f(M(11))
    println("-- scalar")
    g(13)
    println(f"{back(13)}")
    println("-- copy class")
    {
        var c = C(14)
        g(c)
    }
    println("-- end")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d %t.o2.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo -fduck-generics %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo -fduck-generics %s -O2 -o %t.o2.exe --cache-dir %t.o2.d
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines
// CHECK:      dtor 1
// CHECK-NEXT: -- plain temporary
// CHECK-NEXT: dtor 2
// CHECK-NEXT: -- generic lvalue
// CHECK-NEXT: dtor 3
// CHECK-NEXT: -- generic temporary
// CHECK-NEXT: dtor 4
// CHECK-NEXT: -- returned
// CHECK-NEXT: dtor 5
// CHECK-NEXT: -- read only
// CHECK-NEXT: dtor 6
// CHECK-NEXT: -- method lvalue
// CHECK-NEXT: dtor 7
// CHECK-NEXT: -- method temporary
// CHECK-NEXT: dtor 8
// CHECK-NEXT: -- from a generic body
// CHECK-NEXT: dtor 9
// CHECK-NEXT: dtor 10
// CHECK-NEXT: -- generic class over T
// CHECK-NEXT: dtor 12
// CHECK-NEXT: dtor 12
// CHECK-NEXT: dtor 15
// CHECK-NEXT: dtor 15
// CHECK-NEXT: -- fn value
// CHECK-NEXT: dtor 11
// CHECK-NEXT: dtor 11
// CHECK-NEXT: dtor 11
// CHECK-NEXT: dtor 11
// CHECK-NEXT: -- scalar
// CHECK-NEXT: 13
// CHECK-NEXT: -- copy class
// CHECK:      copy dtor 14
// CHECK-NEXT: -- end
