// A global whose initializer cannot run as written in a value built whole
// (a field that can be neither copied nor moved, and a field written after
// it but declared before it) is built in place, field by field, in the
// order written. It is built where its declaration stands among the file's
// other globals, before `main`, and destroyed after `main` in the reverse
// order of construction, as any global is. A global read before its build
// has run reads the zeroed storage every global starts with. `const` and
// `static` globals, a global inside a `module` block and a nested
// initializer built in the order written inside a global are built the
// same way.
//
// `seq` records the order the field values run in: each call appends its
// digit.

import std::io::println

var seq: i64 = 0

fn step(d: i32) -> i32 {
    seq = seq * 10 + d as i64
    return d
}

class Pin {
    pub var v: i32 = 0
    fn Pin(self) { }
    fn Pin(self, v: i32) { self.v = v }
    @copy fn Pin(self, const other: Self) = delete
    @move fn Pin(self, other: Self) = delete
    fn op finally(self) {
        println(f"drop pin {self.v}")
    }
}

class Noisy {
    pub var n: i32 = 0
    fn Noisy(self, n: i32) { self.n = n }
    @copy fn Noisy(self, const other: Self) = delete
    fn op finally(self) {
        println(f"drop noisy {self.n}")
    }
}

// Declared v, p; written p, v below.
struct PinS { var v: i32; var p: Pin }

// Declared inner, w: in order, but `inner` is built in the order written.
struct Outer { var inner: PinS; var w: i32 }

fn peek() -> i32 {
    return later.v + later.p.v
}

var early = peek()
var first = step(1)
var later = PinS { p: Pin(step(2)), v: step(3) }
var mid = Noisy(step(4))
const FIXED = PinS { p: Pin(step(5)), v: step(6) }
var nested = Outer { inner: PinS { p: Pin(step(7)), v: step(8) }, w: step(9) }
static stat = PinS { p: Pin(step(1)), v: step(0) }

module inner {
    pub var deep = PinS { p: Pin(step(2)), v: step(3) }
}

fn main() -> i32 {
    println(f"seq {seq}")
    println(f"early {early} first {first}")
    println(f"later {later.v} {later.p.v}")
    println(f"fixed {FIXED.v} {FIXED.p.v}")
    println(f"nested {nested.inner.v} {nested.inner.p.v} {nested.w}")
    println(f"stat {stat.v} {stat.p.v}")
    println(f"deep {inner::deep.v} {inner::deep.p.v}")
    later.v += 10
    println(f"written {later.v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -O0 -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: %kairo %s -O2 -o %t.o2.exe
// RUN: %t.o2.exe | %FileCheck %s
// The file's globals run in declaration order, each built as written.
// CHECK: seq 1234567891023
// CHECK-NEXT: early 0 first 1
// CHECK-NEXT: later 3 2
// CHECK-NEXT: fixed 6 5
// CHECK-NEXT: nested 8 7 9
// CHECK-NEXT: stat 0 1
// CHECK-NEXT: deep 3 2
// CHECK-NEXT: written 13
// Destroyed after main, the last built first; a record's fields last to first.
// CHECK-NEXT: drop pin 2
// CHECK-NEXT: drop pin 1
// CHECK-NEXT: drop pin 7
// CHECK-NEXT: drop pin 5
// CHECK-NEXT: drop noisy 4
// CHECK-NEXT: drop pin 2
// CHECK-NOT: drop
