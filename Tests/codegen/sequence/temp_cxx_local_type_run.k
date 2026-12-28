// A temporary whose type a C++ function's body declares, which no other body
// can name: a class, one nested in it, an unnamed one, a closure, an instance
// of a template over each or over a member of one, and a class nested in such
// an instance. Each is read beside a checked division, and in the 'return' of
// a function that panics.

ffi "c++" import "temp_cxx_local_type.h"

import std::io::println

struct Bad {
    var n: i32
}

fn local(k: i32) -> i32 {
    return num_of(make_local(k)) / same(1)
}

fn nested(k: i32) -> i32 {
    return num_of(make_nested(k)) / same(1)
}

fn unnamed(k: i32) -> i32 {
    return num_of(make_unnamed(k)) / same(1)
}

fn closure(k: i32) -> i32 {
    return called(make_closure(k)) / same(1)
}

fn boxed(k: i32) -> i32 {
    return make_box(k).num() / same(1)
}

fn boxed_nested(k: i32) -> i32 {
    return make_box_of_nested(k).num() / same(1)
}

fn boxed_unnamed(k: i32) -> i32 {
    return make_box_of_unnamed(k).num() / same(1)
}

fn keyed(k: i32) -> i32 {
    return num_of(make_keyed(k)) / same(1)
}

fn reads(k: i32) -> i32 {
    return num_of(make_reads(k)) / same(1)
}

fn inner(k: i32) -> i32 {
    return num_of(make_inner(k)) / same(1)
}

fn local_or(k: i32) panic(Bad) -> i32 {
    if k > 90 {
        panic Bad { n: k }
    }

    return num_of(make_local(k))
}

fn boxed_or(k: i32) panic(Bad) -> i32 {
    if k > 90 {
        panic Bad { n: k }
    }

    return make_box(k).num()
}

fn main() -> i32 {
    println(f"class {local(1)} {nested(2)} {unnamed(3)} {closure(4)}")
    println(f"instance {boxed(5)} {boxed_nested(6)} {boxed_unnamed(7)}")
    println(f"spelled {keyed(1)} {reads(2)} {inner(3)}")
    try {
        println(f"panics {local_or(8)} {boxed_or(9)}")
        println(f"left {boxed_or(91)}")
    } catch e: Bad {
        println(f"caught {e.n}")
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: %kairo %s -w -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      class 1 2 3 4
// CHECK-NEXT: instance 5 6 7
// CHECK-NEXT: spelled 1 2 3
// CHECK-NEXT: panics 8 9
// CHECK-NEXT: caught 91
