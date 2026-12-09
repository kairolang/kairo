// What the type-check tests compile: sys::simd at each width, and the paths
// through sys::os_str that run sys::text's kernels.

import sys::os_str::*
import sys::simd

fn main() -> i32 {
    var a = __builtin_simd_splat<__builtin_u8x16>(200)
    var b = __builtin_simd_splat<__builtin_i16x16>(-3)
    var c = __builtin_simd_splat<__builtin_f64x8>(1.5)
    var w = simd::widen_lo(a)
    var n = simd::narrow_sat(b, b)
    var r = simd::reverse(c)
    const s = OsStr::of("a path with a few words")
    const t? = to_string(s)
    var o = OsString::from_bytes(s.bytes())
    const x = (simd::add_sat(a, a)[0] as i32) + (w[0] as i32) + (n[0] as i32) + (r[0] as i32) + (simd::native_bits() as i32)
    return x + (o.as_os_str().size() as i32) + (if (t == null) => (1) else => 0)
}
