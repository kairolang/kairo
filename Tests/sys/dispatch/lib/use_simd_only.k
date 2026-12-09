// What the kernel-mode test compiles: sys::simd alone.

import sys::simd

fn main() -> i32 {
    return simd::native_bits() as i32
}
