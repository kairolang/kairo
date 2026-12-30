// Declaring a C++ value, using a C++ operator and reading C++ thread storage
// run C++ code, and each call that does so runs it. `&` of a C++ value is its
// address and runs none, also where its class has an `operator&`
ffi "c++" import "inputs/withheld_effects/records.hh"

import std::io::println

class Derived derives Counted { pub var z: i32 = 1 }

@pure fn unnamed_struct() -> i32 {
    var a: Unnamed
    return a.v
}

@pure fn cxx_base() -> i32 {
    var a: Derived
    return a.z
}

@pure fn nested_in_template() -> i32 {
    var a: Outer<i32>::Inner
    return a.v
}

@pure fn cxx_union() -> i32 {
    var a: Either
    return 1
}

@pure fn enum_operator() -> i32 {
    var x = Flag::flag_a
    return x | Flag::flag_b
}

@pure fn address_operator() -> i32 {
    var a  = Addressed { v: 3 }
    var *p = &a
    return p->v
}

fn static_thread() -> i32 {
    return PerThread::t
}

fn main() -> i32 {
    made = 0
    static_thread()
    static_thread()
    println(f"static thread storage {made}")

    made = 0
    unnamed_struct()
    unnamed_struct()
    println(f"unnamed struct {made}")

    made = 0
    cxx_base()
    cxx_base()
    println(f"c++ base {made}")

    made = 0
    nested_in_template()
    nested_in_template()
    println(f"nested in a template {made}")

    made = 0
    cxx_union()
    cxx_union()
    println(f"union {made}")

    made = 0
    enum_operator()
    enum_operator()
    println(f"enum operator {made}")

    made = 0
    address_operator()
    address_operator()
    println(f"address operator {made}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// CHECK: static thread storage 1
// CHECK-NEXT: unnamed struct 2
// CHECK-NEXT: c++ base 2
// CHECK-NEXT: nested in a template 2
// CHECK-NEXT: union 2
// CHECK-NEXT: enum operator 2
// CHECK-NEXT: address operator 0
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -finfer-purity -o %t.exe --cache-dir %t.d/infer
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s
