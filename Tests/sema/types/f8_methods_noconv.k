// The library's own method bodies are type-checked under the user's flags:
// the f8 methods hold under -fno-implicit-conv, where no widening is implicit.

fn main() -> i32 {
    var x: f8e4m3 = 1.0
    var y: f8e5m2 = 2.0
    var s = x.sqrt().to_bits() + y.fma(y, y).to_bits() + x.abs().to_bits() + y.copysign(y).to_bits()
    if x.is_nan() || y.is_infinite() || x.is_finite() || y.is_zero() || x.is_subnormal() || y.is_normal()
        || x.is_sign_negative() || y.is_unordered(y) {
        return s as i32
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: %kairo %s --type-check-only -fno-implicit-conv
