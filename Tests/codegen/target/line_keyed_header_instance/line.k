// Built with `avx2` in a baseline build: its 256-bit by-value function
// gives it a keyed companion at the `avx` key.

@set_file_target("avx2")

pub fn twice(x: __builtin_f32x8) -> __builtin_f32x8 {
    return x + x
}
