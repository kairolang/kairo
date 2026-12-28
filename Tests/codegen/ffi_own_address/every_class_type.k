// '&' of each type that is a class or an enum to C++ and none in Kairo: an
// array behind a pointer, an atomic, a byte, void and a lane mask; and the
// addresses the compiler takes itself for a cleanup, a slice of an array and
// the braces of a generic type. A header deletes C++'s operator for them all

ffi "c++" import "inputs/none.hh"

import std::io::println

var ended = 0

class Res {
    pub var id: i32

    pub fn Res(self, id: i32) {
        self.id = id
    }

    @move pub fn Res(self, other: Self) {
        self.id  = other.id
        other.id = 0
    }

    fn op finally (self) {
        ended += self.id
    }
}

interface Count {
    fn count(const self) -> i32
}

extend <T> [T;] impl Count {
    pub fn count(const self) -> i32 {
        return self.size() as i32
    }
}

struct <T> Held {
    pub var a: T
    pub var b: Point
}

struct <T> Held<*T> {
    pub var b: Point
    pub var a: *T
}

fn <T> hold(x: T, o: Point) -> Held<T> {
    return Held<T> { a: x, b: o }
}

fn <T impl Count> ask(const x: T) -> i32 {
    return x.count()
}

fn <T> pass(const x: T) -> i32 {
    return 1
}

fn nothing() { }

fn finish(early: bool) {
    var r = Res(5)
    if early {
        r.finally()
    }
}

fn main() -> i32 {
    var grid: [[Point; 2]; 2] = [
        [make_point(1, 2), make_point(3, 4)],
        [make_point(5, 6), make_point(7, 8)],
    ]

    var *row  = &grid[1]
    var *same = &*row
    println(f"{(*same)[1].y} {pass(*row)} {pass(grid)}")

    var three: [Point; 3] = [make_point(1, 1), make_point(2, 2), make_point(3, 3)]
    println(f"{ask(three)}")

    var n: atomic i32 = 3
    n += 4
    var *pn = &n
    println(f"{*pn}")

    var b:  byte = 9 as byte
    var *pb      = &b
    println(f"{*pb as i32}")

    var v:  void = nothing()
    var *pv      = &v
    println(f"{pv == &v}")

    var lanes = __builtin_simd_splat<__builtin_f32x4>(1.0f32)
    var mask  = lanes == lanes
    var *pm   = &mask
    println(f"{pm == &mask}")

    finish(true)
    finish(false)
    println(f"{ended}")

    var i = 7
    var h = hold(&i, make_point(8, 9))
    println(f"{*h.a} {h.b.y}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK:      8 1 1
// CHECK-NEXT: 3
// CHECK-NEXT: 7
// CHECK-NEXT: 9
// CHECK-NEXT: true
// CHECK-NEXT: true
// CHECK-NEXT: 10
// CHECK-NEXT: 7 9
