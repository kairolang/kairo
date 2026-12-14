// Built with `avx`: the 256-bit vector form is the same as `avx2`'s.

@set_file_target("avx")

import self::base

pub fn dbl8_value() -> fn (__builtin_f32x8) -> __builtin_f32x8 {
    return base::dbl8
}
