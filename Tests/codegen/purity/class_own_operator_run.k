// '&' of a value whose C++ class declares an 'operator&' of its own is the
// value's address and does not run it, in a written '&' and where an
// extension's operator takes its operand's address. The class's binary '&'
// takes over no other type's operator, so a function that has none of its
// values keeps its mark

ffi "c++" import "inputs/class_operator/own.hh"

import std::io::println

class Holder {
    pub var n:   i32 = 0
    pub var own: Own
}

extend Own {
    fn op ~(const self) -> i32 {
        return 1
    }
}

fn field(x: i32) -> i32 {
    var h  = Holder()
    var *p = &h.own
    return p->v
}

fn operand(x: i32) -> i32 {
    var h = Holder()
    return ~h.own
}

fn number(x: i32) -> i32 {
    return x & 3
}

fn main() -> i32 {
    field(1)
    field(1)
    println(f"field {take_own_runs()}")
    operand(1)
    operand(1)
    println(f"operand {take_own_runs()}")
    println(f"number {number(7)}")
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
// RUN: { %kairo %s -finfer-purity --print-ir-no-deps 2>&1 || true; } | %FileCheck %s --check-prefix=MARK
// CHECK:      field 0
// CHECK-NEXT: operand 0
// CHECK-NEXT: number 3
// MARK: __attribute{{(__)?}}((const)) signed int number(
