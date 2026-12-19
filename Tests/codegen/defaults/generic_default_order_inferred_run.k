// A generic record's field defaults run in declaration order, each reading the
// fields before it, and then the constructor's body; the record is named with
// its argument inferred from the constructor's argument as well as written.

import std::io::println

fn say(s: string, d: i32) -> i32 {
    println(f"{s} {d}")
    return d
}

class <T> Box {
    pub var a: i32 = say("a", 1)
    pub var b: i32 = say("b", a + 1)
    pub var v: T
    pub fn Box(self, v: T) {
        say("ctor", self.b)
        self.v = v
    }
}

fn main() -> i32 {
    var x = Box<i64>(10)
    var y = Box(20)
    println(f"{x.a} {x.b} {x.v} / {y.a} {y.b} {y.v}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines

// CHECK:      a 1
// CHECK-NEXT: b 2
// CHECK-NEXT: ctor 2
// CHECK-NEXT: a 1
// CHECK-NEXT: b 2
// CHECK-NEXT: ctor 2
// CHECK-NEXT: 1 2 10 / 1 2 20
