// XFAIL: *
// A value that makes an object whose destructor runs in the type the specialization's
// field has, and in no other, is worked out in that type, and the object ends after the
// values of the other fields, as in braces on the concrete type. Such a value has no
// form for the type of the field in the instance.

import std::io::println

struct Alone { var k: i64; var j: i32 }
struct <T> Pick { var v: T; var k: i32; var j: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64; var j: i32 }

class <T> Held {
    pub var t: T

    pub fn Held(self, t: T) {
        self.t = t
    }

    pub fn op finally (self) {
        println("end")
    }
}

class <> Held<i32> {
    pub var t: i32

    pub fn Held(self, t: i32) {
        self.t = t
    }
}

fn next(n: i32) -> i32 {
    println(f"next {n}")
    return n
}

fn <T> held(t: T) -> Held<T> {
    return Held<T>(t)
}

fn <T> inside(const h: Held<T>) -> T {
    return h.t
}

fn alone(n: i32) -> Alone {
    return Alone { k: inside(held(3)) + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn <T> build(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: inside(held(3)) + (if n > 3 => 2147483647 else => 1), j: next(n) }
}

fn main() -> i32 {
    var y: i32 = 3
    println(f"{alone(5).k}")
    println(f"{build(&y, 5).k}")
    println(f"{build(y, 1).k}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT:      next 5
// OUT-NEXT: end
// OUT-NEXT: 2147483650
// OUT-NEXT: next 5
// OUT-NEXT: end
// OUT-NEXT: 2147483650
// OUT-NEXT: next 1
// OUT-NEXT: 4
