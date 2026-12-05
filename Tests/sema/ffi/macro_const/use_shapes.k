// Every place a C macro use can stand, each read as the macro's value: an
// expression with no context (its C type), a typed context (converted as an
// unsuffixed literal), an `eval` constant, an `eval if` condition at file
// scope and in a body, an array length, a generic value argument, a match
// pattern, an f-string hole, and the bodies of Kairo macros, which read it
// where they are used.

ffi "c" import "shapes.h"

import std::io::println

macro sq!(x) { x * x }
macro w_twice! { W! + W! }

eval K: i32 = W! * 2

eval if W! > 2 {
    fn chosen() -> i32 { return 1 }
} else {
    fn chosen() -> i32 { return 0 }
}

fn <eval N: usize> width() -> usize { return N }
fn <eval N: usize> len_of(const a: [i32; N]) -> usize { return N }

fn pick(x: i32) -> i32 {
    match x {
        case W! { return 30 }
        case -W! { return -30 }
        default { return 0 }
    }
}

fn main() -> i32 {
    var plain = W!
    var narrow: u8 = W!
    var arr: [i32; W!] = [1, 2, 3]
    var in_body = 0
    eval if BIG! >= 1000 {
        in_body = 1
    }

    println(f"{plain} {narrow} {K} {chosen()} {in_body}")
    println(f"{len_of(arr)} {width<W!>()} {pick(3)} {pick(-3)} {pick(4)}")
    println(f"{sq!(W!)} {w_twice!} {sq!(sq!(W!))} {count!(W!, W!)}")
    println(f"{W!}{W!}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 3 3 6 1 1
// CHECK-NEXT: 3 3 30 -30 0
// CHECK-NEXT: 9 6 81 2
// CHECK-NEXT: 33
