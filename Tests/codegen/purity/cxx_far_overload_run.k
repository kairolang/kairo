// A C++ function outside a class, a C function and an operator are named in a
// call, and C++ picks the overload among every header of the program. A header
// that only another file imports may declare a better match, so the function
// that a call runs is known nowhere in this file: the caller has its effects,
// whatever the attributes of the overload this file sees.

ffi "c++" import "inputs/far_overload/seen.hh"

import self::inputs::far_overload::better
import std::io::println

@pure
fn by_name() -> i32 {
    var a: Z
    a.v = 1
    return named(a)
}

fn by_template() -> i32 {
    var a: Z
    a.v = 1
    return plain(a)
}

fn negated() -> i32 {
    var a: Z
    a.v = 1
    return -a
}

fn multiplied() -> i32 {
    var a: Z
    var b: Z
    a.v = 1
    b.v = 1
    return a * b
}

fn of_c(x: i32) -> i32 {
    return c_named(x, 1)
}

fn main() -> i32 {
    by_name()
    by_name()
    println(f"by name {better::taken()}")
    by_template()
    by_template()
    println(f"by template {better::taken()}")
    negated()
    negated()
    println(f"negated {better::taken()}")
    multiplied()
    multiplied()
    println(f"multiplied {better::taken()}")
    of_c(1)
    of_c(1)
    println(f"of c {better::taken()}")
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
// CHECK:      by name 2
// CHECK-NEXT: by template 2
// CHECK-NEXT: negated 2
// CHECK-NEXT: multiplied 2
// CHECK-NEXT: of c 2
