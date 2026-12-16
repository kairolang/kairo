import self::b::{
    B,
    take,
}

pub eval fn f(x: usize) -> usize {
    return x
}

pub fn give(const p: [i32; f(3)]) -> i32 {
    return p[0]
}

fn main() -> i32 {
    var mine: [i32; f(3)] = [1, 2, 3]
    var held              = B()
    return take(mine) + give(held.a)
}

// `[i32; f(3)]` is one type in two files that import each other, whichever
// of them asks first.
// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --allow-empty
// CHECK-NOT: error
