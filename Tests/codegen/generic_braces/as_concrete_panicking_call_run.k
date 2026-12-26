// A generic call that may panic, as the value of a field another declaration of the
// record gives a wider type: the instance with the narrow field gets the number, and
// a panic leaves the function before the record is built.

import std::io::println

struct <T> W { var v: T; var k: i32; var j: i32 }
struct <T> W<*T> { var v: *T; var k: i64; var j: i32 }

enum Bad derives i32 { No }

fn <T> checked(t: T, n: i32) panic -> T {
    if n > 4 {
        panic Bad::No
    }

    return t
}

fn <T> make(t: T, n: i32) panic -> W<T> {
    return W<T> { v: t, k: checked(3, n), j: n }
}

fn main() -> i32 {
    var a = try make(true, 4) catch => W<bool> { v: true, k: 9, j: 1 }
    var b = try make(true, 5) catch => W<bool> { v: true, k: 9, j: 1 }
    println(f"value {a.k} {a.j}, panic {b.k} {b.j}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines --input-file=%t.out
// OUT: value 3 4, panic 9 1
