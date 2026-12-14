// Built with `avx2` in a baseline build. It calls instances of generics
// homed in other modules: a library one at a value parameter, and one at a
// 256-bit vector, whose by-value form differs from the compile line's.

@set_file_target("avx2")

import self::base

pub fn low_bit(x: usize) -> usize {
    return __builtin_ctz(x) as usize
}

pub fn wide_sum() -> f32 {
    var v = base::same(__builtin_simd_splat<__builtin_f32x8>(1.5))
    return v[0] + v[7]
}

pub fn wide_keep() -> f32 {
    var v = base::keep(__builtin_simd_splat<__builtin_f32x8>(0.5))
    return v[0] + v[7]
}
