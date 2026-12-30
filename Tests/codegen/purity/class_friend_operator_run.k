// A friend that only its class shows is found for every type made of that class,
// a generic instance or a nullable. So '&' of a Kairo type that holds one runs
// the friend, and the function around it has its effects.

ffi "c++" import "inputs/class_operator/hidden.hh"

import std::io::println

class <T> Box {
    pub var v: i32 = 0
    pub var t: T
}

fn instance(x: i32) -> i32 {
    var b: Box<Hidden>
    var *p             = &b
    return p->v
}

fn nullable(x: i32) -> i32 {
    var h: Hidden
    var n: Hidden? = h
    var *p         = &n
    return 1
}

fn main() -> i32 {
    instance(1)
    instance(1)
    println(f"instance {take_hidden_runs()}")
    nullable(1)
    nullable(1)
    println(f"nullable {take_hidden_runs()}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// CHECK:      instance 2
// CHECK-NEXT: nullable 2
