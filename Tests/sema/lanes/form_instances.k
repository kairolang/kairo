// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The operand rules of a form whose type argument is a type parameter are
// checked at each instance and reported at the use that makes it:
// two lane vector types, a scalar, select's mask,
// a lookup index; a dependent shuffle's R,
// its list length and its indices against the instance's
// N, a value parameter's included; and a type-position
// `__builtin_simd_lane<V>` or `__builtin_simd_mask<V>` at an instance
// where V is no lane type. The valid instances pass.

fn <V, W> mx(a: V, b: W) -> V {
    return __builtin_simd_max(a, b)
}

fn <V, S> mn(a: V, s: S) -> V {
    return __builtin_simd_min(a, s)
}

fn <M, V> sel(m: M, a: V, b: V) -> V {
    return __builtin_simd_select(m, a, b)
}

fn <V, X> lk(t: V, i: X) -> V {
    return __builtin_simd_lookup(t, i)
}

fn <R, V> sh(a: V, b: V) -> R {
    return __builtin_simd_shuffle<R>(a, b, [3, 2, 1, 0])
}

fn <R, V> sh9(a: V) -> R {
    return __builtin_simd_shuffle<R>(a, a, [0, 1, 2, 9])
}

fn <V, eval I: i32> shi(a: V) -> V {
    return __builtin_simd_shuffle<V>(a, a, [0, 1, 2, I])
}

fn <V> lane_local(v: V) -> usize {
    var x: __builtin_simd_lane<V>
    return 0
}

fn <V> mask_of(v: V) -> __builtin_simd_mask<V> {
    var m: __builtin_simd_mask<V>
    return m
}

fn main() -> i32 {
    var f: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var g: __builtin_f32x8 = [1.0, 2.0, 3.0, 4.0, 5.0, 6.0, 7.0, 8.0]
    var i: __builtin_i32x4 = [1, 2, 3, 4]
    var u: __builtin_u8x16 = [0, 1, 2, 3, 4, 5, 6, 7, 8, 9, 10, 11, 12, 13, 14, 15]
    var d: __builtin_f64x2 = [1.0, 2.0]
    var m = f == f
    var m2 = d == d
    var ok1 = mx(f, f)
    var ok2 = sh<__builtin_f32x4, __builtin_f32x8>(g, g)
    var ok3 = sh9<__builtin_f32x4, __builtin_f32x8>(g)
    var ok4 = shi<__builtin_f32x4, 7>(f)
    var ok5 = lk(f, i)
    var ok6 = sel(m, f, f)
    var ok7 = lane_local(f)
    var ok8 = mask_of(i)
    var e1 = mx(f, i)
    var e2 = mn(f, 2.0 as f32)
    var e3 = sel(m2, f, f)
    var e4 = lk(f, u)
    var e5 = lk(i, f)
    var e6 = sh<__builtin_i32x4, __builtin_f32x4>(f, f)
    var e7 = sh<__builtin_u8x16, __builtin_u8x16>(u, u)
    var e8 = sh9<__builtin_f32x4, __builtin_f32x4>(f)
    var e9 = shi<__builtin_f32x4, 8>(f)
    var e10 = lane_local(3)
    var e11 = mask_of(3)
    return 0
}

// --- lit wiring ---
// CHECK: form_instances.k:66:14: error [SC066E]: operands of '__builtin_simd_max' are different lane vector types: '__builtin_f32x4' and '__builtin_i32x4'
// CHECK: form_instances.k:13:12: note [I900N]: in the instance made here, 'V' is '__builtin_f32x4'
// CHECK: form_instances.k:67:14: error [SC066E]: '__builtin_simd_min' mixes '__builtin_f32x4' and 'f32': a scalar is not broadcast
// CHECK: form_instances.k:68:14: error [SC001E]: '__builtin_m64x2' is not the mask of '__builtin_f32x4'
// CHECK: form_instances.k:21:12: note [I900N]: the mask of '__builtin_f32x4' is '__builtin_m32x4'
// CHECK: form_instances.k:69:14: error [SC001E]: the index of '__builtin_simd_lookup' on '__builtin_f32x4' is an integer lane vector of 4 lanes of 32 bits; found '__builtin_u8x16'
// CHECK: form_instances.k:70:14: error [SC001E]: the index of '__builtin_simd_lookup' on '__builtin_i32x4' is an integer lane vector of 4 lanes of 32 bits; found '__builtin_f32x4'
// CHECK: form_instances.k:71:14: error [SC001E]: the result of '__builtin_simd_shuffle' has the operands' lane type 'f32'; '__builtin_i32x4' has 'i32'
// CHECK: form_instances.k:72:14: error [SC001E]: '__builtin_u8x16' has 16 lanes; the index list has 4 elements
// CHECK: form_instances.k:73:14: error [SC001E]: shuffle index 9 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: form_instances.k:74:14: error [SC001E]: shuffle index 8 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: form_instances.k:37:54: note [I900N]: in the instance made here, 'I' is 8
// CHECK: form_instances.k:75:15: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: form_instances.k:76:15: error [SC001E]: '__builtin_simd_mask' needs a lane vector or mask type; 'i32' is neither
