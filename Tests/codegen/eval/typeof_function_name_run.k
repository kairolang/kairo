// `typeof` of a function's name is the function type, as `var g = f` has: a
// free function, a static method and a generic function's written instance. A
// value that is raw by its declaration keeps its type.

import std::io

fn f(x: i32) -> i32 { return x }

fn <T> id(x: T) -> T { return x }

class S { static fn s(x: i32) -> i32 { return x } }

fn main() -> i32 {
    var g = f
    var x: typeof f = f
    var p: unsafe fn (i32) -> i32 = f

    eval if typeof f == fn (i32) -> i32 { io::println("free") }
    eval if typeof (f) == typeof g { io::println("inferred") }
    eval if typeof f == typeof x { io::println("annotated") }
    eval if typeof x == fn (i32) -> i32 { io::println("declared") }
    eval if typeof S::s == fn (i32) -> i32 { io::println("static") }
    eval if typeof id<i32> == fn (i32) -> i32 { io::println("instance") }
    eval if typeof p == unsafe fn (i32) -> i32 { io::println("raw variable") }
    eval if typeof f == unsafe fn (i32) -> i32 { io::println("raw name") }
    io::println(f"{typeof f == fn (i32) -> i32}")
    return x(0)
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --implicit-check-not="raw name"
// CHECK: free
// CHECK-NEXT: inferred
// CHECK-NEXT: annotated
// CHECK-NEXT: declared
// CHECK-NEXT: static
// CHECK-NEXT: instance
// CHECK-NEXT: raw variable
// CHECK-NEXT: true
