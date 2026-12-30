// A division by a constant that is zero in its type is checked at every
// optimization level, also when nothing reads its result.

import std::io::println

fn quotient(x: i32) -> i32 {
    return x / ((255u8 + 1u8) as i32)
}

fn main() -> i32 {
    var x: i32 = 5
    println("start")
    quotient(x) // discard
    println("not reached")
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
// CHECK-DAG: start
// CHECK-DAG: kairo: division by zero
