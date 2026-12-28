// An unmarked argument of an imported C++ type stays off an `@inout` overload:
// an operand of an imported operator written infix, a bit field, a field of a
// packed class, a place reached through a C++ reference, and an object whose class converts to a reference.
ffi "c++" import "unmarked_arg_imported.h"
ffi "c++" import "vector"

import std::io::println

fn op +(@inout a: CV, const b: CV) -> i32 {
    a.v = 7
    return 2
}

fn pick(@inout x: CV) -> i32 {
    x.v = 7
    return 2
}

fn pick(const x: CV) -> i32 {
    return 1
}

fn num(@inout x: i32) -> i32 {
    x = 7
    return 0
}

fn num(const x: i32) -> i32 {
    return x
}

fn <T> any(@inout x: T) -> i32 {
    return 2
}

fn <T> any(const x: T) -> i32 {
    return 1
}

fn conv(@inout x: Target) -> i32 {
    x.v = 7
    return 2
}

fn conv(const x: Source) -> i32 {
    return 1
}

fn main() -> i32 {
    var a = CV()
    var b = CV()
    println(f"infix {a + b} {a.v}")

    var f = Bits()
    var p = Packed()
    println(f"field {num(f.hi)} {num(p.v)} {f.hi} {p.v}")
    println(f"generic {any(f.hi)} {any(p.v)}")

    var h = Holder()
    var v = cxx::std::vector<CV>()
    v.push_back(CV())
    println(f"reference {pick(h.get())} {pick(h[0])} {h.cv.v}")
    println(f"element {pick(v[0])} {pick(v.front())} {v[0].v}")

    var s = Source()
    println(f"converts {conv(s)} {s.t.v}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe %t.O2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe > %t.out
// RUN: %FileCheck %s --match-full-lines < %t.out
// RUN: %kairo %s -O2 -o %t.O2.exe
// RUN: %t.O2.exe > %t.O2.out
// RUN: %FileCheck %s --match-full-lines < %t.O2.out
// CHECK:      infix 1 1
// CHECK-NEXT: field 77 42 77 42
// CHECK-NEXT: generic 1 1
// CHECK-NEXT: reference 1 1 1
// CHECK-NEXT: element 1 1 1
// CHECK-NEXT: converts 1 1
