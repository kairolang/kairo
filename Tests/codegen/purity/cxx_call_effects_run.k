// What a C++ declaration adds to a call counts as an effect of the Kairo
// function around it: a default argument the call leaves out and the
// specialization the call selects. `&` adds nothing: it is the address of the
// object, also where its class has an `operator&` with an effect

ffi "c++" import "inputs/call_effects.hh"

import std::io::println

@no_inline
fn left_out() -> i32 {
    return with_default()
}

@no_inline
fn left_out_object() -> i32 {
    return with_object()
}

@no_inline
fn specialized(x: i32) -> i32 {
    return same<i64>(x)
}

@no_inline
fn address() -> i32 {
    var a  = Watched { v: 3 }
    var *p = &a
    return p->v
}

fn main() -> i32 {
    left_out()
    left_out()
    println(f"default {taken()}")
    left_out_object()
    left_out_object()
    println(f"object {taken()}")
    specialized(1)
    specialized(1)
    println(f"specialized {taken()}")
    address()
    address()
    println(f"address {taken()}")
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
// CHECK:      default 2
// CHECK-NEXT: object 2
// CHECK-NEXT: specialized 2
// CHECK-NEXT: address 0
