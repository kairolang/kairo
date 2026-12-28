// The objects a mixin base may be part of: the class it is made for, what
// derives that class, a class between the two, a chain of mixins, and a generic
// class that names its own instance. Each casts down to its own field, from a
// nonzero offset.

import std::io::println

class First { pub var f: i32 = 100 }

class <X derives K<X>> K {
    pub var h: i32 = 3
    pub fn me(self) -> *X {
        return &self as *X
    }
}

class <X derives Mid<X>> Mid derives K<X> { pub var m: i32 = 4 }

class Leaf derives First, Mid<Leaf> { pub var v: i32 = 11 }

class Below derives Leaf { pub var b: i32 = 12 }

class Between derives First, K<Last> { pub var m: i32 = 5 }

class Last derives Between { pub var v: i32 = 13 }

class <T> Node derives First, K<Node<T>> { pub var v: T }

class Holds { pub var leaf: Leaf }

fn main() {
    var leaf  = Leaf()
    var below = Below()
    var last  = Last()
    var node  = Node<i32> { v: 14 }
    var holds = Holds { leaf: leaf }
    var list  = [below, below]
    println(f"{leaf.me()->v} {below.me()->v} {last.me()->v} {node.me()->v}")
    println(f"{holds.leaf.me()->v} {list[1].me()->v}")

    var k: *K<Leaf> = &below
    println(f"{k->me()->v} {k->h}")
}

// --- lit wiring -----------------------------------------------------------

// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 11 11 13 14
// CHECK-NEXT: 11 11
// CHECK-NEXT: 11 3
