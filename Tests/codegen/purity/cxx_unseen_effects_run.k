// A C++ constructor that runs because nothing else builds the object, a C++
// member's own initializer, and a C++ function that gives a reference: the
// Kairo function around them has their effects, writes through the reference,
// and reads what it refers to each time.

ffi "c++" import "inputs/unseen_effects.hh"

import std::io::println

struct Holder {
    var c: Count
    var k: i32   = 2
}

@no_inline
fn local() -> i32 {
    var w: Count
    return 1
}

@no_inline
fn as_field() -> i32 {
    var h: Holder
    return h.k
}

@no_inline
fn member() -> i32 {
    var d: Numbered
    return 1
}

@no_inline
fn reads_cell() -> i32 {
    return the_cell() + 0
}

@no_inline
fn writes_cell() -> i32 {
    the_cell() = 5
    return 1
}

@no_inline
fn writes_element(p: *Four) -> i32 {
    p->ref(2) = 6
    return 1
}

fn main() -> i32 {
    local()
    println(f"local {made}")
    as_field()
    println(f"field {made}")
    member()
    println(f"member {numbers}")
    var a = reads_cell()
    cell = 2
    var b = reads_cell()
    println(f"cell {a} {b}")
    writes_cell()
    println(f"cell {cell}")
    var f = Four()
    writes_element(&f)
    println(f"element {f.v[2]}")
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
// CHECK:      local 1
// CHECK-NEXT: field 2
// CHECK-NEXT: member 1
// CHECK-NEXT: cell 1 2
// CHECK-NEXT: cell 5
// CHECK-NEXT: element 6
