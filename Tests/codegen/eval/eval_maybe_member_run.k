// `eval(maybe) fn` as a member: a static one runs in an eval binding, an
// instance one is an ordinary method at run time, and both stay one body.

import std::io

class Gauge {
    pub var base: i32

    pub fn Gauge(self, base: i32) {
        self.base = base
    }

    pub static eval(maybe) fn twice(x: i32) -> i32 {
        return x + x
    }

    pub eval(maybe) fn scaled(self, x: i32) -> i32 {
        return x * 3
    }
}

eval FIXED = Gauge::twice(21)

fn main() -> i32 {
    var g = Gauge(5)
    io::println(f"static {FIXED} {Gauge::twice(g.base)}")
    io::println(f"member {g.scaled(g.base)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s
// CHECK: static 42 10
// CHECK-NEXT: member 15
