// A field reached through a C++ reference member is a place, whatever the record
// that holds the reference is: a temporary's too. It is assigned, borrowed and
// passed as `@inout`, a bit-field is assigned, and a method changes the object.
// The object of a compound assignment to a bit-field is evaluated once, however
// many steps lead to the field.
// Moving out of the member copies nothing out of the object it refers to

ffi "c++" import "cxx_ref_member_temporary_run.hh"

import std::io::println

extend i32 {
    fn next(self) {
        self += 1
    }
}

fn add(@inout x: i32) {
    x += 1
}

fn main() -> i32 {
    view().r.plain.next()
    println(f"method: {shared.plain}")
    view().r.plain += 10
    view().r.plain++
    println(f"assign: {shared.plain}")
    add(&view().r.plain)
    var *p = &view().r.plain
    *p += 1
    println(f"borrow: {shared.plain}")
    view().r.a = 5
    view().r.a += 1
    view().r.a++
    println(f"bits: {shared.a}")
    deep().h.r.inner.d = 9
    deep().h.r.arr[1] += 40
    println(f"nested: {shared.inner.d} {shared.arr[1]}")
    counted().h.v.a += 2
    var was = counted().h.v.a++
    println(f"steps: {was} {counted().h.v.a} {calls}")
    moved().r.plain.next()
    println(f"rvalue: {shared.plain}")
    var c = view().r
    c.plain = 0
    println(f"copy: {shared.plain} {view().cr.plain}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      method: 8
// CHECK-NEXT: assign: 19
// CHECK-NEXT: borrow: 21
// CHECK-NEXT: bits: 7
// CHECK-NEXT: nested: 9 42
// CHECK-NEXT: steps: 9 10 3
// CHECK-NEXT: rvalue: 22
// CHECK-NEXT: copy: 22 22
