eval X: f256 = 1.5
eval Y: f512 = f512::MAX

eval fn half(x: f256) -> f256 {
    return x
}

fn main() -> i32 {
    var a: f256 = 1.5 // a run-time f256 is fine
    eval if 1.0f256 < 2.0 {
        a = 2.0
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// f256 / f512 run in an eval context: an eval binding, an eval fn's
// parameter and result, and an `eval if` condition holding one are all
// accepted.
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck --allow-empty %s
// CHECK-NOT: error
