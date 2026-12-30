// Building a value runs the initializer of every field nothing sets, and the
// constructors of its parts, so a function that builds one has the effects of
// those initializers: each call below runs, whether its result is used or not.

import std::io::println

var ticks = 0
fn next() -> i32 {
    ticks += 1
    return ticks
}

struct Id { var v: i32 = next() }
struct Pair {
    var a: Id
    var k: i32
}

class Base { pub var b: i32 = next() }
class Derived derives Base { pub var d: i32 = 1 }
class Made {
    pub var v: i32 = next()
    pub var k: i32
    fn Made(self, k: i32) {
        self.k = k
    }
}

struct Row { var cells: [Id; 3] }

@no_inline
fn literal() -> i32 {
    var s = Id {}
    return 1
}

@no_inline
fn empty_call() -> i32 {
    var b = Base()
    return 1
}

@no_inline
fn no_initializer() -> i32 {
    var s: Id
    return 1
}

@no_inline
fn left_out() -> i32 {
    var p = Pair { k: 4 }
    return p.k
}

@no_inline
fn of_base() -> i32 {
    var d = Derived()
    return d.d
}

@no_inline
fn constructor() -> i32 {
    var m = Made(2)
    return m.k
}

@no_inline
fn elements() -> i32 {
    var a: [Id; 3]
    return 1
}

@no_inline
fn nested_elements() -> i32 {
    var r: Row
    return 1
}

@no_inline
fn in_tuple() -> i32 {
    var t = (Id {}, 2)
    return t.1
}

@no_inline
fn in_nullable() -> i32 {
    var n: Id? = Id {}
    return 1
}

@no_inline
fn fresh() -> Id {
    return Id {}
}

fn count(const name: string) {
    println(f"{name} {ticks}")
    ticks = 0
}

fn main() -> i32 {
    literal()
    count("literal")
    empty_call()
    count("empty_call")
    no_initializer()
    count("no_initializer")
    left_out()
    count("left_out")
    of_base()
    count("of_base")
    constructor()
    count("constructor")
    elements()
    count("elements")
    nested_elements()
    count("nested_elements")
    in_tuple()
    count("in_tuple")
    in_nullable()
    count("in_nullable")

    // two calls with the same arguments give two values
    var a = fresh()
    var b = fresh()
    println(f"fresh {a.v} {b.v}")
    ticks = 0
    var sum = 0
    for i in 0..5 {
        sum += fresh().v
    }

    println(f"in a loop {sum}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      literal 1
// CHECK-NEXT: empty_call 1
// CHECK-NEXT: no_initializer 1
// CHECK-NEXT: left_out 1
// CHECK-NEXT: of_base 1
// CHECK-NEXT: constructor 1
// CHECK-NEXT: elements 3
// CHECK-NEXT: nested_elements 3
// CHECK-NEXT: in_tuple 1
// CHECK-NEXT: in_nullable 1
// CHECK-NEXT: fresh 1 2
// CHECK-NEXT: in a loop 15
