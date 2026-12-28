// A mixin base held outside its class by a generic's body, which only the
// instance shows: the error is at the instance's use, with a note at the place
// in the generic and one per hop of the chain. The same generics at a class
// that is whole are right.

class <X derives K<X>> K {
    pub var h: i32 = 3
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class Q derives K<Q> { pub var q: i32 = 11 }

fn <T> copies(p: *T) -> i32 {
    var t = *p
    return 1
}

fn <T> inner(p: *T) -> i32 {
    var t = *p
    return 1
}

fn <T> outer(p: *T) -> i32 {
    return inner(p)
}

class <T> Box { pub var v: T }

// The base is formed from the argument, which is itself a whole class.
fn <X derives K<X>> forms(p: *X) -> i32 {
    var k = K<X>()
    return k.h
}

fn main() {
    var q        = Q()
    var k: *K<Q> = &q
    copies(&q)
    outer(&q)
    copies(k)
    outer(k)
    forms(&q)
    var whole = Box<Q> { v: q }
    var part  = Box<K<Q>> { v: *k }
}

// --- lit wiring -----------------------------------------------------------

// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: :42:5: error [SC001E]: in 'copies<K<Q>>', variable 't' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :16:9: note [I900N]: hold the whole object, or a pointer to this part of one
// CHECK-DAG: :43:5: error [SC001E]: in 'inner<K<Q>>', variable 't' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :26:12: note [I900N]: in instantiation of 'inner<K<Q>>' required here
// CHECK-DAG: :44:5: error [SC001E]: in 'forms<Q>', variable 'k' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
// CHECK-DAG: :46:{{[0-9]+}}: error [SC001E]: in 'Box<K<Q>>', field 'v' holds a 'K<Q>' by value, and no 'Q' contains this 'K<Q>'
