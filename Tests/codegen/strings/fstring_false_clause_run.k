// A method whose clause, or whose extension's clause, is false for a type gives
// it no text, so an f-string prints the type as if the method were not there:
// the fields of a struct, or the text of another method whose clause is true.

import std::io::println

struct <T> Box {
    var v: T
}

struct <T> Either {
    var v: T
}

struct <T> Own {
    var v: T

    pub fn op as (const self) -> string requires !__builtin_is_same<T, u8>() {
        return "own"
    }
}

extend <T> Box<T> impl ToString requires !__builtin_is_same<T, u8>() {
    pub fn op as (const self) -> string {
        return "box"
    }
}

extend <T> Either<T> impl Repr requires __builtin_is_same<T, u8>() {
    pub fn repr(const self) -> string {
        return "a byte"
    }
}

extend <T> Either<T> impl ToString requires !__builtin_is_same<T, u8>() {
    pub fn op as (const self) -> string {
        return "no byte"
    }
}

fn <T> text(const x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    println(f"{Box<i32> { v: 1 }}")
    println(f"{Box<u8> { v: 1 }}")
    println(f"{Either<u8> { v: 2 }}")
    println(f"{Either<i32> { v: 2 }}")
    println(text(Box<u8> { v: 3 }))
    println(f"{Own<i32> { v: 4 }} {Own<u8> { v: 4 }}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: box
// CHECK-NEXT: Box { v: 1 }
// CHECK-NEXT: a byte
// CHECK-NEXT: no byte
// CHECK-NEXT: Box { v: 3 }
// CHECK-NEXT: own Own { v: 4 }
