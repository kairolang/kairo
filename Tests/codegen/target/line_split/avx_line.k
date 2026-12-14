// Built with `avx2` in a baseline build. It calls the baseline file's
// `inline` bodies and takes their values.

@set_file_target("avx2")

import self::base
import self::avx1_line

pub fn summed() -> f32 {
    var a: [f32; 4] = [1.0, 2.0, 3.0, 4.0]
    return base::sum4(&a)
}

pub fn pick_line() -> fn (*[f32; 4]) -> f32 {
    return base::sum4
}

/// the vector form is `avx`'s in both line files: one copy, one address.
pub fn same_wide() -> bool {
    var mine: fn (__builtin_f32x8) -> __builtin_f32x8 = base::dbl8
    return mine == avx1_line::dbl8_value()
}

pub fn through_value() -> f32 {
    var f = fn (x: __builtin_f32x8) -> __builtin_f32x8 { return x + x }
    var r = base::dbl8(f(__builtin_simd_splat<__builtin_f32x8>(1.5)))
    return r[0] + r[7]
}
