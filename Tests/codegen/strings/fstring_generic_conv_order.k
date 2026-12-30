// A hole in a generic body is evaluated as its instance's concrete hole is.
// A record with an `op as` to string and no `repr()` is converted at its
// hole's turn, before a later hole's call runs, so a later write to the
// record does not show through the earlier hole.

import std::io::*

class Cell {
    pub var v: i32 = 0

    fn Cell(self, v: i32) {
        self.v = v
    }

    pub fn op as (const self) -> string {
        return f"C{self.v}"
    }
}

var GC = Cell(1)

fn set_gc() -> i32 {
    GC.v = 9
    return 0
}

fn <T> around(p: *T, f: fn() -> i32) -> string {
    return f"{*p}{f()}{*p}"
}

fn <T> by_value(x: T, p: *T, f: fn() -> i32) -> string {
    return f"{x}{*p}{f()}{*p}"
}

fn main() -> i32 {
    println(f"concrete {f"{GC}{set_gc()}{GC}"}")

    GC.v = 1
    println(f"generic {around(&GC, set_gc)}")

    GC.v = 1
    println(f"value {by_value(Cell(5), &GC, set_gc)}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: rm -f %t.exe
// RUN: rm -rf %t.d
// RUN: %kairo %s -o %t.exe --cache-dir %t.d
// RUN: %t.exe | %FileCheck %s --match-full-lines
// CHECK:      concrete C10C9
// CHECK-NEXT: generic C10C9
// CHECK-NEXT: value C5C10C9
