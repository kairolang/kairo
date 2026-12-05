// A `(`-led value argument folds to its value, so a type that names a
// different value does not match it.

class <eval N: usize> Arr {
    var data: [i32; N]
}

fn main() -> i32 {
    var a: Arr<(2 + 1)>
    var a4: Arr<4> = a
    var b = Arr<((2 + 1) * 2)>()
    var b4: Arr<4> = b
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: generic_paren_value_arg_reject.k:10:22: error [SC028E]: cannot convert 'Arr<3>' to 'Arr<4>'
// CHECK-DAG: generic_paren_value_arg_reject.k:12:22: error [SC028E]: cannot convert 'Arr<6>' to 'Arr<4>'
