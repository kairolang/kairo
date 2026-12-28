// A hole in a generic body is evaluated as its instance's concrete hole is:
// every `repr()` runs at its hole's turn, left to right. A hole on a
// prvalue, or on a value no later hole can write, calls its `repr()` before
// the hole to its right calls its own, so each value prints the order it
// was read in.

import std::io::*

var LOG: i32 = 0

class Tick {
    pub var v: i32 = 0

    fn Tick(self, v: i32) {
        self.v = v
    }

    pub fn repr(const self) -> string {
        LOG += 1
        return f"{self.v}@{LOG}"
    }
}

var GT = Tick(2)

fn make() -> Tick {
    return Tick(1)
}

fn nop() -> i32 {
    return 0
}

fn <T> param(x: T, p: *T, f: fn() -> i32) -> string {
    return f"{x} {*p}{f()}"
}

fn <T> prvalue(g: fn() -> T, p: *T, f: fn() -> i32) -> string {
    return f"{g()} {*p}{f()}"
}

fn main() -> i32 {
    LOG = 0
    var a = Tick(1)
    println(f"concrete {f"{a} {GT}{nop()}"}")

    LOG = 0
    println(f"param {param(Tick(1), &GT, nop)}")

    LOG = 0
    println(f"prvalue {prvalue(make, &GT, nop)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      concrete 1@1 2@20
// CHECK-NEXT: param 1@1 2@20
// CHECK-NEXT: prvalue 1@1 2@20
