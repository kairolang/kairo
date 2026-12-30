// A field initializer that checks a bound stops the program at the
// construction, before the access it guards.

import std::io::println

var len = 4
var idx = 0
fn check() -> i32 {
    if idx >= len {
        crash!("index too big")
    }

    return idx
}

struct Checked { var k: i32 = check() }

@no_inline
fn guard() -> i32 {
    var c = Checked {}
    return 1
}

@no_inline
fn at(xs: *[i32; 4]) -> i32 {
    guard()
    println("past the guard")
    return xs[0][idx % 4]
}

fn main(argc: i32) -> i32 {
    var xs: [i32; 4] = [1, 2, 3, 4]
    println(f"{at(&xs)}")
    idx = argc * 40
    println(f"{at(&xs)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.out
// RUN: %FileCheck %s --input-file=%t.err --check-prefix=ERR
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe > %t.o2.out 2> %t.o2.err; test $? -eq 134
// RUN: %FileCheck %s --input-file=%t.o2.out
// RUN: %FileCheck %s --input-file=%t.o2.err --check-prefix=ERR
// CHECK:     past the guard
// CHECK:     1
// CHECK-NOT: past the guard
// ERR: index too big
