// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s --match-full-lines --strict-whitespace
//
// A lane vector or mask in an f-string hole prints its lanes as a list,
// `[` lane 0 `, ` ... `]`, each lane exactly as the scalar `v[i]` prints in
// the same hole with the same spec; the spec never pads the brackets or the
// separators. The value is read once, at the hole's turn. A generic
// hole at a lane instance prints the same text. A NaN lane built from bits
// prints as the scalar does.

import std::io

type F4 = __builtin_f32x4

var g: F4 = [1.0, 2.0, 3.0, 4.0]
var calls: i32 = 0

fn bump() -> i32 {
    g[0] = 9.0
    return 7
}

fn make() -> F4 {
    calls += 1
    return [0.5, 0.25, 0.125, 0.0625]
}

fn <T> show(x: T) -> string {
    return f"{x}"
}

fn main() -> i32 {
    var v: F4 = [1.0, -0.0, 2.5, 1e30]
    // CHECK:[1, -0, 2.5, 1e+30]
    io::println(f"{v}")
    var d: __builtin_f64x2 = [1.0, 0.1]
    // CHECK:[1, 0.1] [1.000e+00, 1.000e-01]
    // CHECK-NEXT:[1, 0.1] [1.000e+00, 1.000e-01]
    io::println(f"{d} {d:.3e}")
    io::println(f"[{d[0]}, {d[1]}] [{d[0]:.3e}, {d[1]:.3e}]")
    var w: __builtin_i8x16 = [-128, 127, 0, -1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
    // CHECK:[-128, 127, 0, -1, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12]
    io::println(f"{w}")
    var u: __builtin_u8x16 = __builtin_simd_splat<__builtin_u8x16>(255)
    // CHECK:[0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff, 0xff]
    io::println(f"{u:#x}")
    var i: __builtin_i32x4 = [-2147483647 - 1, 2147483647, 0, 42]
    // CHECK:[-2147483648, 2147483647, 0, 42] [   -2147483648,     2147483647,              0,             42]
    // CHECK-NEXT:[-2147483648, 2147483647, 0, 42] [   -2147483648,     2147483647,              0,             42]
    io::println(f"{i} {i:>14}")
    io::println(f"[{i[0]}, {i[1]}, {i[2]}, {i[3]}] [{i[0]:>14}, {i[1]:>14}, {i[2]:>14}, {i[3]:>14}]")
    var q: __builtin_u64x2 = [0, 18446744073709551615]
    var l: __builtin_i64x2 = [-9223372036854775807 - 1, 9223372036854775807]
    // CHECK:[0, 18446744073709551615] [-9223372036854775808, 9223372036854775807]
    io::println(f"{q} {l}")
    var h: __builtin_i16x8 = [-32768, 32767, 0, 1, -1, 2, -2, 3]
    var hu: __builtin_u16x8 = [65535, 0, 1, 2, 3, 4, 5, 6]
    // CHECK:[-32768, 32767, 0, 1, -1, 2, -2, 3] [0065535, 0000000, 0000001, 0000002, 0000003, 0000004, 0000005, 0000006]
    io::println(f"{h} {hu:07}")
    var m = v < __builtin_simd_splat<F4>(2.0)
    var mm: __builtin_m64x2 = [false, true]
    // CHECK:[true, true, false, false] [false, true]
    io::println(f"{m} {mm}")
    var sp: __builtin_f32x4 = [__builtin_bitcast<f32, u32>(0x7FC00000), __builtin_bitcast<f32, u32>(0xFFC00000), 1.0 / 0.0, -1.0 / 0.0]
    // CHECK:[nan, -nan, inf, -inf]
    io::println(f"{sp}")
    // CHECK:[1, 2, 3, 4] 7 [9, 2, 3, 4]
    io::println(f"{g} {bump()} {g}")
    // CHECK:[0.5, 0.25, 0.125, 0.0625] 1
    io::println(f"{make()} {calls}")
    // CHECK:[1, -0, 2.5, 1e+30] [true, true, false, false]
    io::println(show(v) + " " + show(m))
    var o: F4? = v
    if o != null {
        // CHECK:[1, -0, 2.5, 1e+30] 2.5
        io::println(f"{o} {v[2]}")
    }

    var wide: __builtin_f64x8 = __builtin_simd_splat<__builtin_f64x8>(-2.2250738585072014e-308)
    // CHECK:[-2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308, -2.2250738585072014e-308]
    io::println(f"{wide}")
    // CHECK:[                    -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308,                     -2.2250738585072014e-308]
    io::println(f"{wide:>44}")
    var big: __builtin_f32x16 = __builtin_simd_splat<__builtin_f32x16>(0.5)
    // CHECK:[0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5, 0.5]
    io::println(f"{big}")
    return 0
}
