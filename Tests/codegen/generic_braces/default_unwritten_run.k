// A default that runs code has its turn among the values also where another
// declaration of the record stores a written field at the place this one stores
// the field left out: its positions say nothing about this one's.

import std::io::println

fn say(k: i32) -> i32 {
    println("d")
    return k
}

fn at(k: i32) -> i32 {
    println(f"v{k}")
    return k
}

struct <T> P { var a: i32 = 0; var d: i32 = say(9); var b: i32 = 0 }
struct <T> P<*T> { var q: *T; var a: i32 = 0; var b: i32 = 0; var d: i32 = 0 }

fn <T> make() -> P<T> {
    return P<T> { a: at(1), b: at(2) }
}

fn main() -> i32 {
    var g = make<i32>()
    println(f"{g.a} {g.b} {g.d}")
    var c = P<i32> { a: at(1), b: at(2) }
    println(f"{c.a} {c.b} {c.d}")
    return 0
}

// OUT: v1
// OUT-NEXT: d
// OUT-NEXT: v2
// OUT-NEXT: 1 2 9
// OUT-NEXT: v1
// OUT-NEXT: d
// OUT-NEXT: v2
// OUT-NEXT: 1 2 9

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.out
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --check-prefix=OUT --input-file=%t.out
