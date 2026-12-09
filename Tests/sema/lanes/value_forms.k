// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The lane value forms at the definition: each accepted with its
// type argument written and left out, and the refusals of the form rules,
// each with its message.

eval fn three() -> i32 {
    return 3
}

eval K: i32 = 1 + 2
eval KF: i32 = three()

fn accepted(a: __builtin_f32x4, d: __builtin_f64x4, i: __builtin_i32x4, u: __builtin_u32x4, m: __builtin_m32x4, b: __builtin_u8x16, s: __builtin_i8x16) {
    var x1: __builtin_f32x4 = __builtin_simd_min(a, a)
    var x2: __builtin_f32x4 = __builtin_simd_max<__builtin_f32x4>(a, a)
    var x3: __builtin_i32x4 = __builtin_simd_abs(i)
    var x4: __builtin_f64x4 = __builtin_simd_sqrt<__builtin_f64x4>(d)
    var x5: __builtin_f32x4 = __builtin_simd_fma(a, a, a)
    var x6: __builtin_u32x4 = __builtin_simd_min(u, u)
    var r1: f32 = __builtin_simd_reduce_add(a)
    var r2: u32 = __builtin_simd_reduce_mul<__builtin_u32x4>(u)
    var r3: f64 = __builtin_simd_reduce_min(d)
    var r4: i32 = __builtin_simd_reduce_max(i)
    var r5: u32 = __builtin_simd_reduce_and(u) | __builtin_simd_reduce_or(u) | __builtin_simd_reduce_xor(u)
    var s1: __builtin_f32x8 = __builtin_simd_shuffle<__builtin_f32x8>(a, a, [0, 4, 1, 5, 2, 6, 3, 7])
    var s2: __builtin_f32x4 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [7, K, 0 + 1, 2 as u8])
    var s3: __builtin_m32x8 = __builtin_simd_shuffle<__builtin_m32x8>(m, m, [0, 1, 2, 3, 4, 5, 6, 7])
    var s4: __builtin_f32x4 = __builtin_simd_shuffle<__builtin_f32x4>(s1, s1, [12, 13, 14, 15])
    var l1: __builtin_u8x16 = __builtin_simd_lookup(b, s)
    var l2: __builtin_f32x4 = __builtin_simd_lookup<__builtin_f32x4>(a, u)
}

fn <eval I: i32> pick(a: __builtin_f32x4) -> __builtin_f32x4 {
    return __builtin_simd_shuffle<__builtin_f32x4>(a, a, [I, I, I, 7])
}

fn refused(a: __builtin_f32x4, d: __builtin_f64x4, i: __builtin_i32x4, u: __builtin_u32x4, m: __builtin_m32x4, m8: __builtin_m8x16, b8: __builtin_u8x16, n: i32) {
    var e1 = __builtin_simd_sqrt(i)
    var e2 = __builtin_simd_abs(u)
    var e3 = __builtin_simd_reduce_xor(a)
    var e4 = __builtin_simd_reduce_add(m)
    var e5 = __builtin_simd_min(m, m)
    var e6 = __builtin_simd_fma(a, a)
    var e7 = __builtin_simd_min(a, d)
    var e8 = __builtin_simd_max(a, 1.0)
    var e9 = __builtin_simd_fma<__builtin_i32x4>(i, i, i)
    var e10 = __builtin_simd_min(1.0, 2.0)
    var e11 = __builtin_simd_sqrt<i32>(n)
    var e12 = __builtin_simd_shuffle<__builtin_i32x4>(a, a, [0, 1, 2, 3])
    var e13 = __builtin_simd_shuffle<__builtin_i32x4>(m, m, [0, 1, 2, 3])
    var e14 = __builtin_simd_shuffle<__builtin_m32x4>(i, i, [0, 1, 2, 3])
    var e15 = __builtin_simd_shuffle<__builtin_m32x4>(m8, m8, [0, 1, 2, 3])
    var e16 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [0, 1, 2])
    var e17 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [0, 1, 2, 3, 4])
    var e18 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, i)
    var e19 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [0, 1, 8, -1])
    var e20 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [0, 1, n, 7])
    var e21 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [three(), 0, 1, 2])
    var e22 = __builtin_simd_shuffle<__builtin_f32x4>(a, a, [KF, 0, 1, 2])
    var e23 = __builtin_simd_shuffle<__builtin_f32x4>(a, d, [0, 1, 2, 3])
    var e24 = __builtin_simd_shuffle(a, a, [0, 1, 2, 3])
    var e25 = __builtin_simd_lookup(a, b8)
    var e26 = __builtin_simd_lookup(a, a)
    var e27 = __builtin_simd_lookup(m, i)
    var e28 = __builtin_simd_reduce_or<__builtin_f64x4>(d)
}

// --- lit wiring ---
// CHECK: value_forms.k:39:34: error [SC001E]: '__builtin_simd_sqrt' is not defined for '__builtin_i32x4': it takes float lanes
// CHECK: value_forms.k:40:33: error [SC001E]: '__builtin_simd_abs' is not defined for '__builtin_u32x4': it takes signed integer or float lanes
// CHECK: value_forms.k:41:40: error [SC001E]: '__builtin_simd_reduce_xor' is not defined for '__builtin_f32x4': it takes integer lanes
// CHECK: value_forms.k:42:40: error [SC001E]: '__builtin_simd_reduce_add' is not defined for a mask
// CHECK: value_forms.k:42:40: note [I900N]: reduce a mask with '__builtin_simd_any' or '__builtin_simd_all'
// CHECK: value_forms.k:43:33: error [SC001E]: '__builtin_simd_min' is not defined for a mask
// CHECK: value_forms.k:43:33: note [I900N]: convert the mask with 'as' first
// CHECK: value_forms.k:44:14: error [SC001E]: '__builtin_simd_fma' takes 3 arguments; found 2
// CHECK: value_forms.k:45:36: error [SC066E]: operands of '__builtin_simd_min' are different lane vector types: '__builtin_f32x4' and '__builtin_f64x4'
// CHECK: value_forms.k:46:36: error [SC066E]: '__builtin_simd_max' mixes '__builtin_f32x4' and 'f64': a scalar is not broadcast
// CHECK: value_forms.k:47:14: error [SC001E]: '__builtin_simd_fma' is not defined for '__builtin_i32x4': it takes float lanes
// CHECK: value_forms.k:48:15: error [SC001E]: '__builtin_simd_min' is written '__builtin_simd_min<V>(a, b)'
// CHECK: value_forms.k:49:15: error [SC001E]: '__builtin_simd_sqrt' needs a lane vector or mask type; 'i32' is neither
// CHECK: value_forms.k:49:15: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: value_forms.k:50:15: error [SC001E]: the result of '__builtin_simd_shuffle' has the operands' lane type 'f32'; '__builtin_i32x4' has 'i32'
// CHECK: value_forms.k:51:15: error [SC001E]: a shuffle of masks gives a mask: write '__builtin_m32x4'
// CHECK: value_forms.k:52:15: error [SC001E]: the result of '__builtin_simd_shuffle' has the operands' lane type 'i32'; '__builtin_m32x4' has 'bool'
// CHECK: value_forms.k:53:15: error [SC001E]: a shuffle of masks gives a mask of 8-bit lanes; '__builtin_m32x4' is not one
// CHECK: value_forms.k:54:61: error [SC001E]: '__builtin_f32x4' has 4 lanes; the index list has 3 elements
// CHECK: value_forms.k:55:61: error [SC001E]: '__builtin_f32x4' has 4 lanes; the index list has 5 elements
// CHECK: value_forms.k:56:61: error [SC001E]: the indices of '__builtin_simd_shuffle' are written as a list literal
// CHECK: value_forms.k:57:68: error [SC001E]: shuffle index 8 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: value_forms.k:57:71: error [SC001E]: shuffle index -1 is out of range: the operands have 4 lanes each, so an index is 0 to 7
// CHECK: value_forms.k:58:68: error [SC001E]: a shuffle index is an integer constant; 'n' is a run-time value
// CHECK: value_forms.k:58:68: note [I900N]: '__builtin_simd_lookup' takes run-time indices
// CHECK: value_forms.k:59:62: error [SC001E]: a shuffle index is an integer constant the compiler computes itself; this one calls an 'eval fn'
// CHECK: value_forms.k:60:62: error [SC001E]: a shuffle index is an integer constant the compiler computes itself; this one calls an 'eval fn'
// CHECK: value_forms.k:61:58: error [SC066E]: operands of '__builtin_simd_shuffle' are different lane vector types: '__builtin_f32x4' and '__builtin_f64x4'
// CHECK: value_forms.k:62:15: error [SC001E]: '__builtin_simd_shuffle' is written '__builtin_simd_shuffle<R>(a, b, [i, ...])'
// CHECK: value_forms.k:63:40: error [SC001E]: the index of '__builtin_simd_lookup' on '__builtin_f32x4' is an integer lane vector of 4 lanes of 32 bits; found '__builtin_u8x16'
// CHECK: value_forms.k:64:40: error [SC001E]: the index of '__builtin_simd_lookup' on '__builtin_f32x4' is an integer lane vector of 4 lanes of 32 bits; found '__builtin_f32x4'
// CHECK: value_forms.k:65:37: error [SC001E]: '__builtin_simd_lookup' is not defined for a mask
// CHECK: value_forms.k:65:37: note [I900N]: convert the mask with 'as' first
// CHECK: value_forms.k:66:15: error [SC001E]: '__builtin_simd_reduce_or' is not defined for '__builtin_f64x4': it takes integer lanes
