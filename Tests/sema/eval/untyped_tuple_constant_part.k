// A part an untyped tuple constant does not have is SC192E; the parts it has
// are constants.

eval PAIR = (3, 4)

class <eval N: i32> Buf { var a: i32 = 0 }

fn main() -> i32 {
    var ok: Buf<PAIR.0> = Buf<3>()
    var bad = Buf<PAIR.2>()
    return 0
}
// CHECK: untyped_tuple_constant_part.k:[[#@LINE-3]]:19: error [SC192E]: a generic value argument must be computed at compile time: the value before '.2' has no such field

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
