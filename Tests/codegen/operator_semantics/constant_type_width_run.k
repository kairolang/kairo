// A constant expression has the value its type holds wherever the compiler
// uses it: an index is checked against the wrapped value, a loop that runs no
// turn fills no array, a shift by a loop's variable keeps its mask when the
// loop runs past the width, and a field's initializer is the value the
// expression has.

import std::io::println

struct Wrapped { var v: i32 = (100i8 + 100i8) as i32 }

@no_inline
fn past_the_end(xs: *[i32; 256]) -> i32 {
    return (*xs)[(100i8 + 100i8) as usize]
}

@no_inline
fn not_filled() -> i32 {
    var a: [i32; 16]
    for i in 0usize..((255u8 + 1u8) as usize) {
        a[i & 15] = 5
    }

    return a[3]
}

@no_inline
fn dirty() -> i32 {
    var b: [i32; 64]
    for i in 0usize..64 {
        b[i] = 9
    }

    return b[(b[1] - 6) as usize]
}

// 260 turns
fn counted(x: u32) -> u32 {
    var sum: u32 = 0
    for i in 0u32..(300u32 - ((255u8 + 41u8) as u32)) {
        sum += x << i
    }

    return sum
}

fn main() -> i32 {
    var w = Wrapped {}
    println(f"field {w.v} {(100i8 + 100i8) as i32}")
    println(f"dirty {dirty()}")
    println(f"array {not_filled()}")
    println(f"shift {counted(1)}")
    var xs: [i32; 256]
    println(f"{past_the_end(&xs)} not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %kairo %s -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out --implicit-check-not=reached
// CHECK-DAG: field -56 -56
// CHECK-DAG: array 0
// CHECK-DAG: shift 7
// CHECK-DAG: index {{[0-9]+}} is out of bounds for length 256
