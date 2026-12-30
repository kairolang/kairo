// A value that can be neither copied nor moved is built in its field from
// braces in a generic body where only a specialization has a constructor,
// and where the value's own type is generic.

import std::io::println

class Pin {
    pub var n: i32
    fn Pin(self, n: i32) {
        self.n = n
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

class <T> Held {
    pub var n: i32
    fn Held(self, n: i32) {
        self.n = n
    }

    @copy fn Held(self, const o: Self) = delete
    @move fn Held(self, o: Self) = delete
}

struct <T> P { var g: Pin = Pin(1); var b: i32 = 0 }
struct <T> P<*T> {
    var g: Pin = Pin(1)
    var b: i32 = 0
    fn P(self, k: i32) { }
}

struct <T> Q { var a: i32 = 0; var h: Held<T> = Held<T>(1); var b: i32 = 0 }
struct <T> Q<*T> {
    var a: i32      = 0
    var h: Held<*T> = Held<*T>(1)
    var b: i32      = 0
    fn Q(self, k: i32) { }
}

struct <T> R {
    var h: Held<T> = Held<T>(1)
    var b: i32     = 0
    fn R(self, k: i32) { }
}

fn <T> of_p(t: T) -> i32 {
    var p = P<T> { g: Pin(7), b: 2 }
    return p.g.n + p.b
}

fn <T> of_q(t: T) -> i32 {
    var q = Q<T> { a: 1, h: Held<T>(20), b: 300 }
    return q.a + q.h.n + q.b
}

fn <T> of_r(t: T) -> i32 {
    var r = R<T> { h: Held<T>(5), b: 6 }
    return r.h.n + r.b
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{of_p(1)} {of_p(&x)}")
    println(f"{of_q(1)} {of_q(&x)}")
    println(f"{of_r(1)} {of_r(&x)}")
    return 0
}

// OUT: 9 9
// OUT-NEXT: 321 321
// OUT-NEXT: 11 11

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
