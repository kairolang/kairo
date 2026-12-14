// A generic of another module, instanced at a 256-bit vector.

pub fn <T> same(v: T) -> T {
    return v
}

/// uses the 256-bit instance here too, so this module may home it
pub fn wide_first() -> f32 {
    return same(__builtin_simd_splat<__builtin_f32x8>(2.0))[0]
}

/// instanced at a 256-bit vector only by the line file, which homes it
pub fn <T> keep(v: T) -> T {
    return v
}
