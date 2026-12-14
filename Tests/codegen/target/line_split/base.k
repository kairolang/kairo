// A baseline file: its `inline` bodies are copied into every object that
// calls them, the line files' included.

pub inline fn sum4(p: *[f32; 4]) -> f32 {
    return (*p)[0] + (*p)[1] + (*p)[2] + (*p)[3]
}

/// takes a 256-bit vector by value: its form changes with `avx`.
pub inline fn dbl8(x: __builtin_f32x8) -> __builtin_f32x8 {
    return x + x
}

pub fn pick() -> fn (*[f32; 4]) -> f32 {
    return sum4
}
