// Arithmetic on a constant 'byte' is eight bits wide wherever the compiler uses
// the constant: 0xF0 << 1 is 224 and 0xC0 << 1 is 128.

import std::io::println

@no_inline
fn dirty() -> i32 {
    var b: [i32; 480]
    for i in 0usize..480 {
        b[i] = 9
    }

    return b[(b[1] - 6) as usize]
}

@no_inline
fn tail() -> i32 {
    const n: byte = 0xF0 << 1
    var a: [i32; 480]
    for i in 0usize..(n as usize) {
        a[i] = 5
    }

    return a[400]
}

@no_inline
fn total(xs: *[i32; 16]) -> i32 {
    const n: byte = 0xC0 << 1
    var s: i32 = 0
    for i in 0usize..(400usize - (n as usize)) {
        s += (*xs)[i]
    }

    return s
}

fn main() -> i32 {
    println(f"dirty {dirty()}")
    println(f"tail {tail()}")
    var ones: [i32; 16] = [1; 16]
    println(f"{total(&ones)} not reached")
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
// CHECK-DAG: dirty 9
// CHECK-DAG: tail 0
// CHECK-DAG: index 16 is out of bounds for length 16
