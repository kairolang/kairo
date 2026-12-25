// The pointers that cast down to a type parameter T: one whose type names T
// needs no check, in the mixin, in a free function and through a mixin chain;
// a *B under `T derives B` is checked with `as *T?` when B has a virtual
// method, and is a claim in `unsafe` when it has none. Each class keeps its
// base at a nonzero offset, so a cast that did not adjust would read another
// field.

import std::io::println

class First { pub var f: i32 = 100 }

class <X derives K<X>> K {
    pub var h: i32 = 3
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class <X derives Mid<X>> Mid derives K<X> { pub var m: i32 = 4 }

class Leaf derives First, K<Leaf> { pub var v: i32 = 11 }

class Deep derives First, Mid<Deep> { pub var v: i32 = 12 }

fn <T derives K<T>> down(p: *K<T>) -> *T {
    return p as *T
}

fn <T derives K<T>> through_a_variable(t: *T) -> *T {
    var k: *K<T> = t
    return k as *T
}

class V {
    pub var x: i32 = 1
    pub virtual fn k(const self) -> i32 {
        return 0
    }
}

class Va derives V { pub var v: i32 = 13 }

class Vb derives V { pub var v: i32 = 14 }

fn <T derives V> checked(p: *V) -> *T? {
    return p as *T?
}

class B { pub var x: i32 = 1 }

class C derives First, B { pub var v: i32 = 15 }

fn <T derives B> claimed(p: *B) -> *T {
    return unsafe (p as unsafe *T as *T)
}

fn main() {
    var leaf = Leaf()
    var deep = Deep()
    println(
        f"{leaf.me()->v} {down<Leaf>(&leaf)->v} {through_a_variable(&leaf)->v}",
    )

    println(
        f"{deep.me()->v} {down<Deep>(&deep)->v} {through_a_variable(&deep)->v}",
    )

    var va    = Va()
    var *hit? = checked<Va>(&va)
    if hit? {
        println(f"{hit->v}")
    }

    println(f"{checked<Vb>(&va) == &null}")

    var c = C()
    println(f"{claimed<C>(&c)->v}")
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 11 11 11
// CHECK-NEXT: 12 12 12
// CHECK-NEXT: 13
// CHECK-NEXT: true
// CHECK-NEXT: 15
