// A C++ function's default float argument, left out of a Kairo call, arrives
// with the value C++ gives it: the smallest and largest finite values, -0.0,
// and the infinities and NaN, which have no literal.

ffi "c++" import "inputs/float_defaults.h"

fn main() -> i32 {
    if !same_bits(d_denorm(1), 5e-324) {
        return 1
    }

    if !same_bits(d_max(1), f64::MAX) {
        return 2
    }

    if !same_bits(d_neg_zero(1), -0.0) {
        return 3
    }

    if !same_bits(d_tenth(1), -0.1) {
        return 4
    }

    if f_denorm(1) == 0.0 {
        return 5
    }

    if f_lowest(1) != f32::MIN {
        return 6
    }

    if d_inf(1) != f64::INFINITY {
        return 7
    }

    if d_neg_inf(1) != f64::NEG_INFINITY {
        return 8
    }

    var n = d_nan(1)
    if n == n {
        return 9
    }

    if f_inf(1) != f32::INFINITY {
        return 10
    }

    if l_tenth(1) == 0.0 {
        return 11
    }

    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe
