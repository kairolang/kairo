// An unmarked number, pointer or enum goes to the by-value overload beside an
// `@inout` one and keeps its value; a record passed by value is copied once,
// from a `@copy` constructor that takes a mutable source as well.
import std::io::println

enum Side {
    Left,
    Right,
}

class Copied {
    pub var a: i64 = 0
    pub var n: i64 = 0
    pub var c: i64 = 0

    fn Copied(self) { }

    @copy fn Copied(self, other: Copied) {
        self.a = other.a
        self.n = other.n + 1
    }
}

fn pick(@inout x: f64) -> i32 {
    x = 9.0
    return 2
}

fn pick(x: f64) -> i32 {
    return 1
}

fn pick(@inout x: i32) -> i32 {
    x = 9
    return 4
}

fn pick(const x: i32) -> i32 {
    return 3
}

fn ptr(@inout x: *i32) -> i32 {
    return 2
}

fn ptr(x: *i32) -> i32 {
    return 1
}

fn side(@inout x: Side) -> i32 {
    x = Side::Right
    return 2
}

fn side(x: Side) -> i32 {
    return 1
}

fn <T> gen(@inout x: T) -> i32 {
    return 2
}

fn <T> gen(x: T) -> i32 {
    return 1
}

fn copied(@inout x: Copied) -> i64 {
    x.a = 7
    return 200
}

fn copied(x: Copied) -> i64 {
    x.a = 9
    return x.n
}

fn main() -> i32 {
    var f: f64 = 2.5
    var i: i32 = 4
    println(f"number {pick(f)} {f} {pick(i)} {i}")

    var *p = &i
    println(f"pointer {ptr(p)}")

    var s = Side::Left
    println(f"enum {side(s)} {s == Side::Left}")
    println(f"generic {gen(i)} {gen(f)}")

    var c = Copied()
    println(f"copies {copied(c)} {c.a}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe > %t.O2.out
// RUN: %FileCheck %s --match-full-lines < %t.O2.out
// CHECK:      number 1 2.5 3 4
// CHECK-NEXT: pointer 1
// CHECK-NEXT: enum 1 true
// CHECK-NEXT: generic 1 1
// CHECK-NEXT: copies 1 0
