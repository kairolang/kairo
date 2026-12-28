// A field's initializer that crashes stops the program where the value is
// built, and one that prints prints there, also when nothing reads the value.

import std::io::println

var zero = 0
fn says() -> i32 {
    println("built")
    return 1
}

struct Says { var x: i32 = says() }
struct Divides { var x: i32 = 10 / zero }

@no_inline
fn prints() -> i32 {
    var s = Says {}
    return 1
}

@no_inline
fn divides() -> i32 {
    var d = Divides {}
    return 1
}

fn main() -> i32 {
    prints()
    divides()
    println("not reached")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out --implicit-check-not=reached
// RUN: %FileCheck %s --input-file=%t.err --check-prefix=ERR
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2> %t.o2.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out --implicit-check-not=reached
// RUN: %FileCheck %s --input-file=%t.o2.err --check-prefix=ERR
// CHECK: built
// ERR: kairo: division by zero
