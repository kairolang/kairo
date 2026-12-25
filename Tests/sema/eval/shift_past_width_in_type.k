// An array length and a value argument are constants: a shift count past the
// width of the shifted type is SC262E there, not the count modulo the width.
eval ONE: i32 = 1
eval S: i32 = 33

class <eval N: i32> Buf {
    fn Buf(self) { }
}

fn main() -> i32 {
    var a: [i32; ONE << S]
    var b: Buf<(ONE << S)>
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s
// CHECK-DAG: shift_past_width_in_type.k:11:25: error [SC262E]: shift count 33 is not below the width of 'i32' (32 bits)
// CHECK-DAG: shift_past_width_in_type.k:12:24: error [SC262E]: shift count 33 is not below the width of 'i32' (32 bits)
