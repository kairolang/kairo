// A value in braces that is a bit-field, a field of a packed record or a
// vector's lane is read before the constructor takes it: no reference
// binds one. In a generic body and at a concrete type, beside a
// specialization with a constructor and where every declaration has one, and
// as an element of an array field.

import std::io::println

struct Bits { @fieldwidth(3) var a: u32; @fieldwidth(9) var b: u32 }
@packed struct Tight { var a: u8; var b: u32 }

struct <T> P { var a: u32 = 0; var l: [u32; 2] = [0, 0] }
struct <T> P<*T> {
    var a: u32      = 0
    var l: [u32; 2] = [0, 0]
    fn P(self, k: i32) { }
}

struct <T> C {
    var a: u32 = 0
    fn C(self, k: i32) { }
}

fn <T> bits(t: T, k: Bits) -> u32 {
    var p = P<T> { a: k.b, l: [k.a, k.b] }
    return p.a + p.l[0] + p.l[1]
}

fn <T> tight(t: T, k: Tight) -> u32 {
    var p = P<T> { a: k.b }
    return p.a
}

fn <T> ctor(t: T, k: Bits) -> u32 {
    var c = C<T> { a: k.b }
    return c.a
}

fn main() -> i32 {
    var x: i32 = 5
    var b      = Bits { a: 1, b: 77 }
    var t      = Tight { a: 1, b: 70000 }
    println(f"bits {bits(1, b)} {bits(&x, b)}")
    println(f"tight {tight(1, t)} {tight(&x, t)}")
    println(f"ctor {ctor(1, b)}")
    var p = P<i32> { a: b.b }
    var q = P<*i32> { a: b.a }
    println(f"concrete {p.a} {q.a}")
    return 0
}

// OUT: bits 155 155
// OUT-NEXT: tight 70000 70000
// OUT-NEXT: ctor 77
// OUT-NEXT: concrete 77 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
