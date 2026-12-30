// A constant divisor has the value its type holds: `255u8 + 1u8` is 0, so a
// division by it crashes, also when nothing reads the quotient.

import std::io::println

@no_inline
fn narrow(x: u8) -> u8 {
    return x / (255u8 + 1u8)
}

@no_inline
fn product(x: u8) -> u8 {
    return x / ((250u8 * 2u8) + 12u8)
}

@no_inline
fn wide(x: u32) -> u32 {
    return x % (0xFFFF_FFFFu32 + 1u32)
}

@no_inline
fn assigning(x: u8) -> u8 {
    var r = x
    r /= (255u8 + 1u8)
    return r
}

@no_inline
fn not_zero(x: u8) -> u8 {
    return x / (255u8 + 3u8)
}

fn main(argc: i32) -> i32 {
    println(f"quotient {not_zero(8)}")
    if argc == 1 {
        narrow(7)
    }

    if argc == 2 {
        product(7)
    }

    if argc == 3 {
        wide(7)
    }

    if argc == 4 {
        assigning(7)
    }

    println("not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2a.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2a.out --implicit-check-not=reached
// RUN: %t.o2.exe 1 > %t.o2b.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2b.out --implicit-check-not=reached
// RUN: %t.o2.exe 1 2 > %t.o2c.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2c.out --implicit-check-not=reached
// RUN: %t.o2.exe 1 2 3 > %t.o2d.out 2>&1; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2d.out --implicit-check-not=reached
// CHECK-DAG: quotient 4
// CHECK-DAG: kairo: division by zero
