// Statics of `extend` blocks for two instances of one generic record, with
// different parameter lists, beside a generic block's static of the same
// name: each call runs the static Kairo resolved it to. `Box<i64>::make(3)`
// is the i64 block's (204), never the i32 block's that the literal would
// pick by its C++ type, and `make(1, 2)` is the generic block's.

import std::io::println

class <T> Box { var v: T }

extend Box<i32> {
    static fn make(x: i32) -> i32 {
        return x + 104
    }
}

extend Box<i64> {
    static fn make(x: i64) -> i32 {
        return 201 + (x as i32)
    }
}

extend <K> Box<K> {
    static fn make(x: K, y: K) -> i32 {
        return 300
    }
}

fn main() -> i32 {
    var a = Box<i64>::make(3)
    var b = Box<i32>::make(3)
    var c = Box<i64>::make(1, 2)
    println(f"{a} {b} {c}")
    // CHECK: 204 107 300
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
// Each instance's statics are in a struct of its own, named by the
// instance's arguments; the generic block's stay in the record's.
// RUN: { %kairo %s --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=CXX
// CXX-DAG: struct __kairo_ext_Box__of_signed_sint {
// CXX-DAG: struct __kairo_ext_Box__of_signed_slong{{(_slong)?}} {
// CXX-DAG: struct __kairo_ext_Box {
