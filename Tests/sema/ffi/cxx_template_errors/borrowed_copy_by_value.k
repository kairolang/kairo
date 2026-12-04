ffi "c++" import "inputs/by_value.h"

pub class Mv {
    pub var v: i32
    pub fn Mv(self) = default

    @move
    pub fn Mv(self, other: Self) {
        self.v  = other.v
        other.v = 0
    }
}

fn give(const m: Mv) -> i32 {
    return take_by_value(m)
}

fn main() -> i32 {
    return give(Mv()) - 1
}

// --- lit wiring ---
// A borrowed value of a Kairo record that cannot be copied, passed to a C++
// parameter taking it by value: type checking sees that copy itself and
// reports SC182E at the argument, before any C++ body is compiled.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
//
// CHECK: borrowed_copy_by_value.k:15:26: error [SC182E]: cannot copy a value of type 'Mv': it declares a move constructor and no copy constructor
