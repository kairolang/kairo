// A `void` parameter with a default, followed by a parameter without one:
// a call that omits it runs the default once per call, after the explicit
// arguments, and passes the unit. The default `()` has no effect; a `void`
// call as the default runs at each call that omits it and never at one that
// passes the argument. Free functions (erased: the `void` parameter takes no
// argument slot), a method, a generic function.

// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::io::*

var trace: i32 = 0

fn bump() {
    trace = trace * 10 + 1
}

fn step(d: i32) -> i32 {
    trace = trace * 10 + d
    return d
}

fn plain(a: void = (), z: i32) -> i32 {
    return z
}

fn effect(a: void = bump(), z: i32) -> i32 {
    return z
}

fn two(a: void = bump(), b: void = bump(), z: i32) -> i32 {
    return z
}

fn <T> gen(a: void = bump(), x: T) -> T {
    return x
}

class Box {
    var k: i32 = 40

    fn get(self, a: void = bump(), z: i32) -> i32 {
        return self.k + z
    }
}

fn main() -> i32 {
    println(f"{plain(z: 1)} {trace}")
    // CHECK: 1 0

    trace = 0
    var e = effect(z: step(2))
    println(f"{e} {trace}")
    // CHECK: 2 21

    trace = 0
    var p = effect((), 3)
    println(f"{p} {trace}")
    // CHECK: 3 0

    trace = 0
    var t = two(z: step(4))
    println(f"{t} {trace}")
    // CHECK: 4 411

    trace = 0
    var g = gen(x: 5) + (gen(x: 6 as i64) as i32)
    println(f"{g} {trace}")
    // CHECK: 11 11

    trace = 0
    var b = Box()
    var m = b.get(z: step(2))
    println(f"{m} {trace}")
    // CHECK: 42 21
    return 0
}
