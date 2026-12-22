// Built with `avx2` in a baseline build: its 256-bit by-value function
// gives it a keyed companion beside the baseline one.

@set_file_target("avx2")

ffi "c++" import "lib.hh" as h

import self::base

pub fn twice(x: __builtin_f32x8) -> __builtin_f32x8 {
    return x + x
}

pub fn step(x: i32) -> i32 {
    return base::half(unsafe h::linked(x))
}
