// Braces of a generic body at an instance whose class is an aggregate, where a
// specialization of the record has a constructor and a value after a class value
// leaves the function: the class value is an `if` that picks one of two locals to
// move, a new object, and a local a closure has captured.

import std::io::println

class Buf {
    pub var n: i32
    fn Buf(self, n: i32) {
        self.n = n
    }

    fn op finally(self) {
        println(f"drop {self.n}")
    }

    @move fn Buf(self, other: Self) = default
}

struct <T> One { var a: Buf = Buf(0); var k: i32 = 0 }
struct <T> One<*T> {
    var a: Buf = Buf(0)
    var k: i32 = 0
    fn One(self, z: i32) { }
}

fn <T> picked(t: T, k: bool, n: i32) -> i32 {
    var x = Buf(n)
    var z = Buf(n + 1)
    var y = One<T> { a: (if (k) => x else => z), k: ({ if n > 7 { return 0 } n }) }
    println(f"picked {y.a.n} {y.k}")
    return 1
}

fn <T> made(t: T, q: i32) -> i32 {
    var y = One<T> { a: Buf(50), k: ({ if q > 7 { return 0 } q }) }
    println(f"own {y.a.n} {y.k}")
    return 1
}

fn <T> captured(t: T, q: i32) -> i32 {
    var b = Buf(q)
    var c = fn (z: i32)|*b| -> i32 { return b->n + z }
    var w = c(1)
    var y = One<T> { a: b, k: ({ if q > 7 { return 0 } q }) }
    println(f"own {y.a.n} {w}")
    return 1
}

fn main() -> i32 {
    println("first")
    picked(1, true, 3)
    println("second leaves")
    picked(1, false, 10)
    println("first leaves")
    picked(1, true, 10)
    println("made")
    made(1, 5)
    println("made leaves")
    made(1, 9)
    println("captured")
    captured(1, 5)
    println("captured leaves")
    captured(1, 9)
    return 0
}

// OUT:      first
// OUT-NEXT: picked 3 3
// OUT-NEXT: drop 3
// OUT-NEXT: drop 4
// OUT-NEXT: second leaves
// OUT-NEXT: drop 11
// OUT-NEXT: drop 10
// OUT-NEXT: first leaves
// OUT-NEXT: drop 10
// OUT-NEXT: drop 11
// OUT-NEXT: made
// OUT-NEXT: own 50 5
// OUT-NEXT: drop 50
// OUT-NEXT: made leaves
// OUT-NEXT: drop 50
// OUT-NEXT: captured
// OUT-NEXT: own 5 6
// OUT-NEXT: drop 5
// OUT-NEXT: drop 5
// OUT-NEXT: captured leaves
// OUT-NEXT: drop 9
// OUT-NEXT: drop 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
