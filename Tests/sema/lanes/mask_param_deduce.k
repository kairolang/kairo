// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A lane query parameter (`m: __builtin_simd_mask<V>`) is a non-deduced
// context: V is read from the other arguments and the mask argument is then
// checked against the mask of that V. With nothing else to deduce V from,
// the call does not deduce; a mask of another lane type is refused.

fn <V> sel(m: __builtin_simd_mask<V>, a: V, b: V) -> V {
    return __builtin_simd_select<V>(m, a, b)
}

fn <V> mask_only(m: __builtin_simd_mask<V>) -> i32 {
    return 0
}

fn <V> lane_first(x: __builtin_simd_lane<V>, v: V) -> __builtin_simd_lane<V> {
    return x
}

fn <V> wrap(m: __builtin_simd_mask<V>, a: V) -> V {
    return sel(m, a, a)
}

fn main() -> i32 {
    var a: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var b: __builtin_f32x4 = [4.0, 3.0, 2.0, 1.0]
    var i: __builtin_i32x4 = [1, 2, 3, 4]
    var d: __builtin_f64x2 = [1.0, 2.0]
    var r1                 = sel(a > b, a, b)
    var r2                 = sel(i == i, a, b)
    var r3                 = lane_first(2.0 as f32, a)
    var r4                 = wrap(a < b, a)
    // CHECK: mask_param_deduce.k:[[@LINE+1]]:14: error [SC063E]: no matching overload for call to 'sel'
    var e1 = sel(d == d, a, b)
    // CHECK: mask_param_deduce.k:[[@LINE+1]]:14: error [SC063E]: no matching overload for call to 'mask_only'
    var e2 = mask_only(a > b)
    return 0
}
