// The place and the values of a method of an atomic are evaluated once, in the
// order written, named arguments as well.

import std::io::println

struct Cell {
    var n:    atomic i64 = 1
    var want: i64        = 1
}

@no_inline
fn cell(c: *Cell) -> *Cell {
    println("place")
    return c
}

@no_inline
fn wanted(c: *Cell) -> *i64 {
    println("expected")
    return &c->want
}

@no_inline
fn value(v: i64) -> i64 {
    println(f"value {v}")
    return v
}

fn main() -> i32 {
    var c  = Cell()
    var *p = &c
    println(f"{cell(p)->n.compare_exchange(&*wanted(p), value(2))}")
    p->want = 2
    println(
        f"{cell(p)->n.compare_exchange(desired: value(3), expected: &*wanted(p))} {p->n}",
    )

    // The value is read before the call that changes it.
    var v: i64 = 4
    p->want = 3
    println(
        f"{p->n.compare_exchange(desired: v, success: MemoryOrder::AcqRel, expected: &*({ v = 9; wanted(p) }))} {p->n} {v}",
    )

    cell(p)->n.store(order: MemoryOrder::Release, value: value(5))
    println(f"{p->n}")
    return 0
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK: place
// CHECK-NEXT: expected
// CHECK-NEXT: value 2
// CHECK-NEXT: true
// CHECK-NEXT: place
// CHECK-NEXT: value 3
// CHECK-NEXT: expected
// CHECK-NEXT: true 3
// CHECK-NEXT: expected
// CHECK-NEXT: true 4 9
// CHECK-NEXT: place
// CHECK-NEXT: value 5
// CHECK-NEXT: 5
