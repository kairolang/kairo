// A constructor that crashes stops the program where a variable of its type is
// declared, also when nothing reads the variable.

import std::io::println

struct Stops {
    var v: i32
    fn Stops(self) {
        crash!("stop")
    }
}

@no_inline
fn declares() -> i32 {
    var s: Stops
    return 1
}

fn main() -> i32 {
    println("start")
    declares()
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
// CHECK: start
// ERR: stop
