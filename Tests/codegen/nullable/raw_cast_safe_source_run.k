// A safe pointer cast to a nullable raw pointer of a derived class is a
// checked downcast: null where the object is no such class. In a generic body
// the classes meet per instance, and the same class passes.

import std::io::println

class Base {
    pub var a: i32 = 1
    fn Base(self) { }
    virtual fn id(self) -> i32 { return 1 }
}

class Derived derives Base {
    pub var b: i32 = 7
    fn Derived(self) { Base::Base(self) }
    override fn id(self) -> i32 { return 2 }
}

fn down(p: *Base) {
    var unsafe *d? = p as (unsafe *Derived)?
    if d? {
        println(f"hit {unsafe d->b}")
    } else {
        println("miss")
    }
}

fn <T> same(p: *T) -> bool {
    var unsafe *q? = p as (unsafe *T)?
    return q?
}

fn up(p: *Derived) {
    var unsafe *b? = p as (unsafe *Base)?
    if b? {
        println(f"up {unsafe b->a}")
    }
}

fn main() -> i32 {
    var base    = Base()
    var derived = Derived()
    down(&base)
    down(&derived)
    println(f"same {same(&base)}")
    up(&derived)
    return 0
}

// --- lit wiring ---
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      miss
// CHECK-NEXT: hit 7
// CHECK-NEXT: same true
// CHECK-NEXT: up 1
