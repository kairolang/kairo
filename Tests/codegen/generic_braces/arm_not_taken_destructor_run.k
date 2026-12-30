// The same for a value that makes an object with a destructor in the type no instance
// takes and none in the one they take.

import std::io::println

struct <T> Pick { var v: T; var k: i32 }
struct <T> Pick<*T> { var v: *T; var k: i64 }

class <T> Held {
    pub var t: T

    pub fn Held(self, t: T) {
        self.t = t
    }

    pub fn op finally (self) {
        eval if sizeof T == 8 {
            compile_error!("four bytes at the most")
        }

        println("end")
    }
}

class <> Held<i32> {
    pub var t: i32

    pub fn Held(self, t: i32) {
        self.t = t
    }
}

fn <T> held(t: T) -> Held<T> {
    return Held<T>(t)
}

fn <T> inside(const h: Held<T>) -> T {
    return h.t
}

fn <T> build(t: T, n: i32) -> Pick<T> {
    return Pick<T> { v: t, k: inside(held(3)) + (if n > 3 => 2147483647 else => 1) }
}

fn main() -> i32 {
    var y: i32 = 3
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
// OUT: 4
