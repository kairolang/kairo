// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The five core forms: splat, select, any, all, bitmask, with the
// type argument written or taken from the argument that fixes it, and
// their refusals (mixed types, a scalar, the select mask, spelling and type argument; R020E for an unknown form).

fn accepted(a: __builtin_f32x4, d: __builtin_f64x4, m: __builtin_m32x4) -> u64 {
    var s: __builtin_f32x4 = __builtin_simd_splat<__builtin_f32x4>(1.0)
    var ms: __builtin_m64x4 = __builtin_simd_splat<__builtin_m64x4>(true)
    var x: __builtin_f32x4 = __builtin_simd_select(m, a, s)
    var y: __builtin_f64x4 = __builtin_simd_select<__builtin_f64x4>(ms, d, d)
    var z: __builtin_m32x4 = __builtin_simd_select(m, m, m)
    var p: bool = __builtin_simd_any(m) && __builtin_simd_all<__builtin_m32x4>(a == a)
    return __builtin_simd_bitmask(m)
}

fn refused(a: __builtin_f32x4, d: __builtin_f64x4, m: __builtin_m32x4) {
    // CHECK: forms.k:[[@LINE+2]]:14: error [R020E]: unknown intrinsic '__builtin_simd_foo'
    // CHECK: forms.k:[[@LINE+1]]:14: note [I900N]: the forms are splat, select, any, all, bitmask, min, max, abs, sqrt, fma, reduce_add, reduce_mul, reduce_min, reduce_max, reduce_and, reduce_or, reduce_xor, shuffle, lookup, is_vector, is_mask, lane_count, lane and mask
    var e1 = __builtin_simd_foo(a)
    // CHECK: forms.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_simd_splat' is written '__builtin_simd_splat<V>(x)'
    var e2 = __builtin_simd_splat(1.0)
    // CHECK: forms.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_simd_splat' needs a lane vector or mask type; 'i32' is neither
    var e3 = __builtin_simd_splat<i32>(1)
    // CHECK: forms.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_simd_select' takes 3 arguments; found 2
    var e4 = __builtin_simd_select(m, a)
    // CHECK: forms.k:[[@LINE+2]]:36: error [SC001E]: '__builtin_m32x4' is not the mask of '__builtin_f64x4'
    // CHECK: forms.k:[[@LINE+1]]:36: note [I900N]: the mask of '__builtin_f64x4' is '__builtin_m64x4'
    var e5 = __builtin_simd_select(m, d, d)
    // CHECK: forms.k:[[@LINE+1]]:42: error [SC066E]: operands of '__builtin_simd_select' are different lane vector types: '__builtin_f32x4' and '__builtin_f64x4'
    var e6 = __builtin_simd_select(m, a, d)
    // CHECK: forms.k:[[@LINE+1]]:42: error [SC066E]: '__builtin_simd_select' mixes '__builtin_f32x4' and 'f64': a scalar is not broadcast
    var e7 = __builtin_simd_select(m, a, 1.0)
    // CHECK: forms.k:[[@LINE+1]]:33: error [SC001E]: '__builtin_simd_any' needs a mask type; '__builtin_f32x4' is not one
    var e8 = __builtin_simd_any(a)
    // CHECK: forms.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_simd_all' needs a mask type; '__builtin_f32x4' is not one
    var e9 = __builtin_simd_all<__builtin_f32x4>(a)
    // CHECK: forms.k:[[@LINE+1]]:15: error [SC001E]: '__builtin_simd_any' is a builtin form and is only called
    var e10 = __builtin_simd_any
}
