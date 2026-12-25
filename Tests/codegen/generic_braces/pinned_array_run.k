// An array literal whose elements can be neither copied nor moved, in braces of
// a generic body: each element is built in its place in the array, in the
// order written, whichever declaration of the record serves the instance.

import std::io::println

var seq: i32 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d
    return d
}

class Pin {
    pub var v: i32
    fn Pin(self, v: i32) {
        self.v = v
    }

    @copy fn Pin(self, const o: Self) = delete
    @move fn Pin(self, o: Self) = delete
}

struct <T> F {
    var a: i32      = 0
    var p: [Pin; 2] = [Pin(0), Pin(0)]
    fn F(self, n: i32) { }
}

struct <T> F<*T> { var a: i32 = 0; var p: [Pin; 2] = [Pin(0), Pin(0)] }

fn <T> build(t: T) -> i32 {
    var f = F<T> { a: step(1), p: [Pin(step(2)), Pin(step(3))] }
    return f.a * 100 + f.p[0].v * 10 + f.p[1].v
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"primary {build(1)}")
    println(f"partial {build(&x)}")
    println(f"order {seq}")
    return 0
}

// OUT: primary 123
// OUT-NEXT: partial 123
// OUT-NEXT: order 123123

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
