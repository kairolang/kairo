// Fields of every kind take their value by name where only a specialization
// has a constructor: a constant, a pointer, a function, a nullable, a tuple, a
// zero-sized one, and a bit-field of a record held in an enum's payload.

import std::io::println

fn twice(x: i32) -> i32 {
    return x * 2
}

struct Unit { }

struct <T> P {
    const a: i32            = 0
    var   u: Unit           = Unit { }
    var   r: *i32
    var   f: fn(i32) -> i32
    var   o: i32?           = null
    var   t: (i32, i32)     = (1, 2)
}

struct <T> P<*T> {
    var   r: *i32
    const a: i32            = 0
    var   f: fn(i32) -> i32
    var   t: (i32, i32)     = (1, 2)
    var   u: Unit           = Unit { }
    var   o: i32?           = null
}

struct <T> In { var a: i32 = 0; @fieldwidth(9) var b: u32 = 0 }
struct <T> In<*T> {
    @fieldwidth(9) var b: u32 = 0
    var                a: i32 = 0
    fn In(self, k: i32) { }
}

enum <T> E {
    Two { x: In<T>, y: i32 },
    None,
}

fn <T> make(t: T, q: *i32) -> i32 {
    var p = P<T> { a: 3, u: Unit { }, r: q, f: twice, o: 4, t: (5, 6) }
    return p.a + *p.r + p.f(10) + unwrap!(p.o) + p.t.0 + p.t.1
}

fn <T> held(t: T) -> E<T> {
    return E<T>::Two { x: In<T> { a: 1, b: 300 }, y: 3 }
}

fn main() -> i32 {
    var x: i32 = 5
    println(f"{make(1, &x)} {make(&x, &x)}")
    var e = held(1)
    match e {
        case .Two(const x, const y) {
            println(f"{x.a} {x.b} {y}")
        }
        default { println("none") }
    }

    var g = held(&x)
    match g {
        case .Two(const x, const y) {
            println(f"{x.a} {x.b} {y}")
        }
        default { println("none") }
    }

    return 0
}

// OUT: 43 43
// OUT-NEXT: 1 300 3
// OUT-NEXT: 1 300 3

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
