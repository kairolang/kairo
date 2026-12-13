// A `void` parameter takes `()`, a `void` local or a `void` call. Each
// argument is evaluated once, left to right, as any other. A `void` call
// used as a value is still called; a `fn(void, i32, void) -> i32` value and
// a closure with a `void` parameter are called the same way.

// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s --match-full-lines

import std::io::*

var trace: i32 = 0

fn effect() -> void {
    trace = trace * 10 + 1
}

fn two() -> i32 {
    trace = trace * 10 + 2
    return 7
}

fn take(a: void, x: i32, b: void) -> i32 {
    return x * 2
}

fn ignore(a: void) -> void {
    return a
}

fn done() -> void {
    return ()
}

fn main() -> i32 {
    var u: void
    var v = ()
    var w = effect()
    println(f"{trace}")
    println(f"{take((), 3, u)}")
    trace = 0
    var r = take(effect(), two(), effect())
    println(f"{r} {trace}")
    var g: fn(void, i32, void) -> i32 = take
    println(f"{g((), 5, v)}")
    var c = fn (a: void, n: i32) -> i32 { return n + 1 }
    println(f"{c(w, 1)}")
    trace = 0
    ignore(ignore(effect()))
    done()
    println(f"{trace}")
    return 0
}

// CHECK: 1
// CHECK-NEXT: 6
// CHECK-NEXT: 14 121
// CHECK-NEXT: 10
// CHECK-NEXT: 2
// CHECK-NEXT: 1
