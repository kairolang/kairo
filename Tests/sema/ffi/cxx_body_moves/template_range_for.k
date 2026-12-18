// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
//
// The move walk instantiates the body of a C++ template member on demand. A
// range-for in it is built for the instance with no parser running, so it
// has no current scope to name its begin and end variables by: the walk of
// `clear` read a null scope and crashed the compiler.

ffi "c++" import "inputs/range_for.h"

class Holder {
    pub var m: Bag<[string]>

    pub fn drop(self) {
        self.m.clear()
    }
}

class Named {
    pub var m: Bag<string>

    pub fn drop(self) {
        self.m.clear()
    }
}

fn main() -> i32 {
    var h = Holder()
    h.drop()
    var n = Named()
    n.drop()
    return 0
}

// --- lit wiring ---
// CHECK-NOT: Stack dump
// CHECK-NOT: PLEASE submit
// CHECK-NOT: error
