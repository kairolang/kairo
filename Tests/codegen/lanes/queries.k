// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// The lane queries on every kind of type: the predicates on the
// 42 types, an alias and other types; `__builtin_simd_lane` and
// `__builtin_simd_mask` in a type position, concrete and over a type
// parameter (a generic `hsum` and a `requires` that equates the lane type
// with `f32`); `lane_count` as an array extent and in a body's `eval if`,
// decided per instance; and a declaration-scope `eval if` on lane facts.

import std::io

type f32x8 = __builtin_f32x8

struct Holder {
    var v: __builtin_f32x4
}

fn <V> hsum(v: V) -> __builtin_simd_lane<V> requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_reduce_add(v)
}

fn <V> only_f32(v: V) -> f32 requires __builtin_is_same<__builtin_simd_lane<V>, f32>() {
    return __builtin_simd_reduce_max(v)
}

fn <V> widths(v: V) -> usize {
    var bytes: [u8; __builtin_simd_lane_count<V>()]
    eval if __builtin_simd_lane_count<V>() == 4 {
        return 100 + bytes.size()
    } else {
        return bytes.size()
    }
}

eval if __builtin_simd_lane_count<__builtin_f32x8>() == 8 && __builtin_simd_is_mask<__builtin_m32x4>() && sizeof __builtin_f32x8 == 32 && alignof __builtin_f32x4 == 16 {
    fn picked() -> i32 {
        return 1
    }
} else {
    fn picked() -> i32 {
        return 2
    }
}

/// The lane type and mask of every one of the 42 types, as the queries
/// name them: each binding type-checks only if the query is that type.
fn all_types() -> usize {
    var n: usize = 0
    var vecs: usize = 0
    var msks: usize = 0
    var v0: __builtin_i8x16
    var w0: __builtin_i8x16
    var l0: __builtin_simd_lane<__builtin_i8x16> = v0[0]
    var m0: __builtin_simd_mask<__builtin_i8x16> = v0 == w0
    n += __builtin_simd_lane_count<__builtin_i8x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i8x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i8x16>() && !__builtin_simd_is_mask<__builtin_i8x16>() && __builtin_simd_all(m0)) => (1) else => 0
    var v1: __builtin_i8x32
    var w1: __builtin_i8x32
    var l1: __builtin_simd_lane<__builtin_i8x32> = v1[0]
    var m1: __builtin_simd_mask<__builtin_i8x32> = v1 == w1
    n += __builtin_simd_lane_count<__builtin_i8x32>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i8x32>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i8x32>() && !__builtin_simd_is_mask<__builtin_i8x32>() && __builtin_simd_all(m1)) => (1) else => 0
    var v2: __builtin_i8x64
    var w2: __builtin_i8x64
    var l2: __builtin_simd_lane<__builtin_i8x64> = v2[0]
    var m2: __builtin_simd_mask<__builtin_i8x64> = v2 == w2
    n += __builtin_simd_lane_count<__builtin_i8x64>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i8x64>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i8x64>() && !__builtin_simd_is_mask<__builtin_i8x64>() && __builtin_simd_all(m2)) => (1) else => 0
    var v3: __builtin_u8x16
    var w3: __builtin_u8x16
    var l3: __builtin_simd_lane<__builtin_u8x16> = v3[0]
    var m3: __builtin_simd_mask<__builtin_u8x16> = v3 == w3
    n += __builtin_simd_lane_count<__builtin_u8x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u8x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u8x16>() && !__builtin_simd_is_mask<__builtin_u8x16>() && __builtin_simd_all(m3)) => (1) else => 0
    var v4: __builtin_u8x32
    var w4: __builtin_u8x32
    var l4: __builtin_simd_lane<__builtin_u8x32> = v4[0]
    var m4: __builtin_simd_mask<__builtin_u8x32> = v4 == w4
    n += __builtin_simd_lane_count<__builtin_u8x32>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u8x32>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u8x32>() && !__builtin_simd_is_mask<__builtin_u8x32>() && __builtin_simd_all(m4)) => (1) else => 0
    var v5: __builtin_u8x64
    var w5: __builtin_u8x64
    var l5: __builtin_simd_lane<__builtin_u8x64> = v5[0]
    var m5: __builtin_simd_mask<__builtin_u8x64> = v5 == w5
    n += __builtin_simd_lane_count<__builtin_u8x64>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u8x64>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u8x64>() && !__builtin_simd_is_mask<__builtin_u8x64>() && __builtin_simd_all(m5)) => (1) else => 0
    var v6: __builtin_i16x8
    var w6: __builtin_i16x8
    var l6: __builtin_simd_lane<__builtin_i16x8> = v6[0]
    var m6: __builtin_simd_mask<__builtin_i16x8> = v6 == w6
    n += __builtin_simd_lane_count<__builtin_i16x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i16x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i16x8>() && !__builtin_simd_is_mask<__builtin_i16x8>() && __builtin_simd_all(m6)) => (1) else => 0
    var v7: __builtin_i16x16
    var w7: __builtin_i16x16
    var l7: __builtin_simd_lane<__builtin_i16x16> = v7[0]
    var m7: __builtin_simd_mask<__builtin_i16x16> = v7 == w7
    n += __builtin_simd_lane_count<__builtin_i16x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i16x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i16x16>() && !__builtin_simd_is_mask<__builtin_i16x16>() && __builtin_simd_all(m7)) => (1) else => 0
    var v8: __builtin_i16x32
    var w8: __builtin_i16x32
    var l8: __builtin_simd_lane<__builtin_i16x32> = v8[0]
    var m8: __builtin_simd_mask<__builtin_i16x32> = v8 == w8
    n += __builtin_simd_lane_count<__builtin_i16x32>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i16x32>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i16x32>() && !__builtin_simd_is_mask<__builtin_i16x32>() && __builtin_simd_all(m8)) => (1) else => 0
    var v9: __builtin_u16x8
    var w9: __builtin_u16x8
    var l9: __builtin_simd_lane<__builtin_u16x8> = v9[0]
    var m9: __builtin_simd_mask<__builtin_u16x8> = v9 == w9
    n += __builtin_simd_lane_count<__builtin_u16x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u16x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u16x8>() && !__builtin_simd_is_mask<__builtin_u16x8>() && __builtin_simd_all(m9)) => (1) else => 0
    var v10: __builtin_u16x16
    var w10: __builtin_u16x16
    var l10: __builtin_simd_lane<__builtin_u16x16> = v10[0]
    var m10: __builtin_simd_mask<__builtin_u16x16> = v10 == w10
    n += __builtin_simd_lane_count<__builtin_u16x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u16x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u16x16>() && !__builtin_simd_is_mask<__builtin_u16x16>() && __builtin_simd_all(m10)) => (1) else => 0
    var v11: __builtin_u16x32
    var w11: __builtin_u16x32
    var l11: __builtin_simd_lane<__builtin_u16x32> = v11[0]
    var m11: __builtin_simd_mask<__builtin_u16x32> = v11 == w11
    n += __builtin_simd_lane_count<__builtin_u16x32>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u16x32>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u16x32>() && !__builtin_simd_is_mask<__builtin_u16x32>() && __builtin_simd_all(m11)) => (1) else => 0
    var v12: __builtin_i32x4
    var w12: __builtin_i32x4
    var l12: __builtin_simd_lane<__builtin_i32x4> = v12[0]
    var m12: __builtin_simd_mask<__builtin_i32x4> = v12 == w12
    n += __builtin_simd_lane_count<__builtin_i32x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i32x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i32x4>() && !__builtin_simd_is_mask<__builtin_i32x4>() && __builtin_simd_all(m12)) => (1) else => 0
    var v13: __builtin_i32x8
    var w13: __builtin_i32x8
    var l13: __builtin_simd_lane<__builtin_i32x8> = v13[0]
    var m13: __builtin_simd_mask<__builtin_i32x8> = v13 == w13
    n += __builtin_simd_lane_count<__builtin_i32x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i32x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i32x8>() && !__builtin_simd_is_mask<__builtin_i32x8>() && __builtin_simd_all(m13)) => (1) else => 0
    var v14: __builtin_i32x16
    var w14: __builtin_i32x16
    var l14: __builtin_simd_lane<__builtin_i32x16> = v14[0]
    var m14: __builtin_simd_mask<__builtin_i32x16> = v14 == w14
    n += __builtin_simd_lane_count<__builtin_i32x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i32x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i32x16>() && !__builtin_simd_is_mask<__builtin_i32x16>() && __builtin_simd_all(m14)) => (1) else => 0
    var v15: __builtin_u32x4
    var w15: __builtin_u32x4
    var l15: __builtin_simd_lane<__builtin_u32x4> = v15[0]
    var m15: __builtin_simd_mask<__builtin_u32x4> = v15 == w15
    n += __builtin_simd_lane_count<__builtin_u32x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u32x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u32x4>() && !__builtin_simd_is_mask<__builtin_u32x4>() && __builtin_simd_all(m15)) => (1) else => 0
    var v16: __builtin_u32x8
    var w16: __builtin_u32x8
    var l16: __builtin_simd_lane<__builtin_u32x8> = v16[0]
    var m16: __builtin_simd_mask<__builtin_u32x8> = v16 == w16
    n += __builtin_simd_lane_count<__builtin_u32x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u32x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u32x8>() && !__builtin_simd_is_mask<__builtin_u32x8>() && __builtin_simd_all(m16)) => (1) else => 0
    var v17: __builtin_u32x16
    var w17: __builtin_u32x16
    var l17: __builtin_simd_lane<__builtin_u32x16> = v17[0]
    var m17: __builtin_simd_mask<__builtin_u32x16> = v17 == w17
    n += __builtin_simd_lane_count<__builtin_u32x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u32x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u32x16>() && !__builtin_simd_is_mask<__builtin_u32x16>() && __builtin_simd_all(m17)) => (1) else => 0
    var v18: __builtin_i64x2
    var w18: __builtin_i64x2
    var l18: __builtin_simd_lane<__builtin_i64x2> = v18[0]
    var m18: __builtin_simd_mask<__builtin_i64x2> = v18 == w18
    n += __builtin_simd_lane_count<__builtin_i64x2>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i64x2>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i64x2>() && !__builtin_simd_is_mask<__builtin_i64x2>() && __builtin_simd_all(m18)) => (1) else => 0
    var v19: __builtin_i64x4
    var w19: __builtin_i64x4
    var l19: __builtin_simd_lane<__builtin_i64x4> = v19[0]
    var m19: __builtin_simd_mask<__builtin_i64x4> = v19 == w19
    n += __builtin_simd_lane_count<__builtin_i64x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i64x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i64x4>() && !__builtin_simd_is_mask<__builtin_i64x4>() && __builtin_simd_all(m19)) => (1) else => 0
    var v20: __builtin_i64x8
    var w20: __builtin_i64x8
    var l20: __builtin_simd_lane<__builtin_i64x8> = v20[0]
    var m20: __builtin_simd_mask<__builtin_i64x8> = v20 == w20
    n += __builtin_simd_lane_count<__builtin_i64x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_i64x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_i64x8>() && !__builtin_simd_is_mask<__builtin_i64x8>() && __builtin_simd_all(m20)) => (1) else => 0
    var v21: __builtin_u64x2
    var w21: __builtin_u64x2
    var l21: __builtin_simd_lane<__builtin_u64x2> = v21[0]
    var m21: __builtin_simd_mask<__builtin_u64x2> = v21 == w21
    n += __builtin_simd_lane_count<__builtin_u64x2>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u64x2>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u64x2>() && !__builtin_simd_is_mask<__builtin_u64x2>() && __builtin_simd_all(m21)) => (1) else => 0
    var v22: __builtin_u64x4
    var w22: __builtin_u64x4
    var l22: __builtin_simd_lane<__builtin_u64x4> = v22[0]
    var m22: __builtin_simd_mask<__builtin_u64x4> = v22 == w22
    n += __builtin_simd_lane_count<__builtin_u64x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u64x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u64x4>() && !__builtin_simd_is_mask<__builtin_u64x4>() && __builtin_simd_all(m22)) => (1) else => 0
    var v23: __builtin_u64x8
    var w23: __builtin_u64x8
    var l23: __builtin_simd_lane<__builtin_u64x8> = v23[0]
    var m23: __builtin_simd_mask<__builtin_u64x8> = v23 == w23
    n += __builtin_simd_lane_count<__builtin_u64x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_u64x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_u64x8>() && !__builtin_simd_is_mask<__builtin_u64x8>() && __builtin_simd_all(m23)) => (1) else => 0
    var v24: __builtin_f32x4
    var w24: __builtin_f32x4
    var l24: __builtin_simd_lane<__builtin_f32x4> = v24[0]
    var m24: __builtin_simd_mask<__builtin_f32x4> = v24 == w24
    n += __builtin_simd_lane_count<__builtin_f32x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f32x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f32x4>() && !__builtin_simd_is_mask<__builtin_f32x4>() && __builtin_simd_all(m24)) => (1) else => 0
    var v25: __builtin_f32x8
    var w25: __builtin_f32x8
    var l25: __builtin_simd_lane<__builtin_f32x8> = v25[0]
    var m25: __builtin_simd_mask<__builtin_f32x8> = v25 == w25
    n += __builtin_simd_lane_count<__builtin_f32x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f32x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f32x8>() && !__builtin_simd_is_mask<__builtin_f32x8>() && __builtin_simd_all(m25)) => (1) else => 0
    var v26: __builtin_f32x16
    var w26: __builtin_f32x16
    var l26: __builtin_simd_lane<__builtin_f32x16> = v26[0]
    var m26: __builtin_simd_mask<__builtin_f32x16> = v26 == w26
    n += __builtin_simd_lane_count<__builtin_f32x16>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f32x16>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f32x16>() && !__builtin_simd_is_mask<__builtin_f32x16>() && __builtin_simd_all(m26)) => (1) else => 0
    var v27: __builtin_f64x2
    var w27: __builtin_f64x2
    var l27: __builtin_simd_lane<__builtin_f64x2> = v27[0]
    var m27: __builtin_simd_mask<__builtin_f64x2> = v27 == w27
    n += __builtin_simd_lane_count<__builtin_f64x2>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f64x2>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f64x2>() && !__builtin_simd_is_mask<__builtin_f64x2>() && __builtin_simd_all(m27)) => (1) else => 0
    var v28: __builtin_f64x4
    var w28: __builtin_f64x4
    var l28: __builtin_simd_lane<__builtin_f64x4> = v28[0]
    var m28: __builtin_simd_mask<__builtin_f64x4> = v28 == w28
    n += __builtin_simd_lane_count<__builtin_f64x4>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f64x4>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f64x4>() && !__builtin_simd_is_mask<__builtin_f64x4>() && __builtin_simd_all(m28)) => (1) else => 0
    var v29: __builtin_f64x8
    var w29: __builtin_f64x8
    var l29: __builtin_simd_lane<__builtin_f64x8> = v29[0]
    var m29: __builtin_simd_mask<__builtin_f64x8> = v29 == w29
    n += __builtin_simd_lane_count<__builtin_f64x8>() + __builtin_simd_lane_count<__builtin_simd_mask<__builtin_f64x8>>() * 0
    vecs += if (__builtin_simd_is_vector<__builtin_f64x8>() && !__builtin_simd_is_mask<__builtin_f64x8>() && __builtin_simd_all(m29)) => (1) else => 0
    var k0 = __builtin_simd_splat<__builtin_m8x16>(true)
    var b0: __builtin_simd_lane<__builtin_m8x16> = k0[0]
    var s0: __builtin_simd_mask<__builtin_m8x16> = k0
    n += __builtin_simd_lane_count<__builtin_m8x16>()
    msks += if (__builtin_simd_is_mask<__builtin_m8x16>() && !__builtin_simd_is_vector<__builtin_m8x16>() && b0 && __builtin_simd_all(s0)) => (1) else => 0
    var k1 = __builtin_simd_splat<__builtin_m8x32>(true)
    var b1: __builtin_simd_lane<__builtin_m8x32> = k1[0]
    var s1: __builtin_simd_mask<__builtin_m8x32> = k1
    n += __builtin_simd_lane_count<__builtin_m8x32>()
    msks += if (__builtin_simd_is_mask<__builtin_m8x32>() && !__builtin_simd_is_vector<__builtin_m8x32>() && b1 && __builtin_simd_all(s1)) => (1) else => 0
    var k2 = __builtin_simd_splat<__builtin_m8x64>(true)
    var b2: __builtin_simd_lane<__builtin_m8x64> = k2[0]
    var s2: __builtin_simd_mask<__builtin_m8x64> = k2
    n += __builtin_simd_lane_count<__builtin_m8x64>()
    msks += if (__builtin_simd_is_mask<__builtin_m8x64>() && !__builtin_simd_is_vector<__builtin_m8x64>() && b2 && __builtin_simd_all(s2)) => (1) else => 0
    var k3 = __builtin_simd_splat<__builtin_m16x8>(true)
    var b3: __builtin_simd_lane<__builtin_m16x8> = k3[0]
    var s3: __builtin_simd_mask<__builtin_m16x8> = k3
    n += __builtin_simd_lane_count<__builtin_m16x8>()
    msks += if (__builtin_simd_is_mask<__builtin_m16x8>() && !__builtin_simd_is_vector<__builtin_m16x8>() && b3 && __builtin_simd_all(s3)) => (1) else => 0
    var k4 = __builtin_simd_splat<__builtin_m16x16>(true)
    var b4: __builtin_simd_lane<__builtin_m16x16> = k4[0]
    var s4: __builtin_simd_mask<__builtin_m16x16> = k4
    n += __builtin_simd_lane_count<__builtin_m16x16>()
    msks += if (__builtin_simd_is_mask<__builtin_m16x16>() && !__builtin_simd_is_vector<__builtin_m16x16>() && b4 && __builtin_simd_all(s4)) => (1) else => 0
    var k5 = __builtin_simd_splat<__builtin_m16x32>(true)
    var b5: __builtin_simd_lane<__builtin_m16x32> = k5[0]
    var s5: __builtin_simd_mask<__builtin_m16x32> = k5
    n += __builtin_simd_lane_count<__builtin_m16x32>()
    msks += if (__builtin_simd_is_mask<__builtin_m16x32>() && !__builtin_simd_is_vector<__builtin_m16x32>() && b5 && __builtin_simd_all(s5)) => (1) else => 0
    var k6 = __builtin_simd_splat<__builtin_m32x4>(true)
    var b6: __builtin_simd_lane<__builtin_m32x4> = k6[0]
    var s6: __builtin_simd_mask<__builtin_m32x4> = k6
    n += __builtin_simd_lane_count<__builtin_m32x4>()
    msks += if (__builtin_simd_is_mask<__builtin_m32x4>() && !__builtin_simd_is_vector<__builtin_m32x4>() && b6 && __builtin_simd_all(s6)) => (1) else => 0
    var k7 = __builtin_simd_splat<__builtin_m32x8>(true)
    var b7: __builtin_simd_lane<__builtin_m32x8> = k7[0]
    var s7: __builtin_simd_mask<__builtin_m32x8> = k7
    n += __builtin_simd_lane_count<__builtin_m32x8>()
    msks += if (__builtin_simd_is_mask<__builtin_m32x8>() && !__builtin_simd_is_vector<__builtin_m32x8>() && b7 && __builtin_simd_all(s7)) => (1) else => 0
    var k8 = __builtin_simd_splat<__builtin_m32x16>(true)
    var b8: __builtin_simd_lane<__builtin_m32x16> = k8[0]
    var s8: __builtin_simd_mask<__builtin_m32x16> = k8
    n += __builtin_simd_lane_count<__builtin_m32x16>()
    msks += if (__builtin_simd_is_mask<__builtin_m32x16>() && !__builtin_simd_is_vector<__builtin_m32x16>() && b8 && __builtin_simd_all(s8)) => (1) else => 0
    var k9 = __builtin_simd_splat<__builtin_m64x2>(true)
    var b9: __builtin_simd_lane<__builtin_m64x2> = k9[0]
    var s9: __builtin_simd_mask<__builtin_m64x2> = k9
    n += __builtin_simd_lane_count<__builtin_m64x2>()
    msks += if (__builtin_simd_is_mask<__builtin_m64x2>() && !__builtin_simd_is_vector<__builtin_m64x2>() && b9 && __builtin_simd_all(s9)) => (1) else => 0
    var k10 = __builtin_simd_splat<__builtin_m64x4>(true)
    var b10: __builtin_simd_lane<__builtin_m64x4> = k10[0]
    var s10: __builtin_simd_mask<__builtin_m64x4> = k10
    n += __builtin_simd_lane_count<__builtin_m64x4>()
    msks += if (__builtin_simd_is_mask<__builtin_m64x4>() && !__builtin_simd_is_vector<__builtin_m64x4>() && b10 && __builtin_simd_all(s10)) => (1) else => 0
    var k11 = __builtin_simd_splat<__builtin_m64x8>(true)
    var b11: __builtin_simd_lane<__builtin_m64x8> = k11[0]
    var s11: __builtin_simd_mask<__builtin_m64x8> = k11
    n += __builtin_simd_lane_count<__builtin_m64x8>()
    msks += if (__builtin_simd_is_mask<__builtin_m64x8>() && !__builtin_simd_is_vector<__builtin_m64x8>() && b11 && __builtin_simd_all(s11)) => (1) else => 0
    return n * 10000 + vecs * 100 + msks
}

fn main() -> i32 {
    // CHECK: true false true 8 64
    io::println(f"{__builtin_simd_is_vector<__builtin_f32x4>()} {__builtin_simd_is_vector<__builtin_m32x4>()} {__builtin_simd_is_mask<__builtin_m8x64>()} {__builtin_simd_lane_count<f32x8>()} {__builtin_simd_lane_count<__builtin_m8x64>()}")
    // CHECK: false false false false false false false
    io::println(f"{__builtin_simd_is_vector<i32>()} {__builtin_simd_is_vector<f32>()} {__builtin_simd_is_vector<[f32; 4]>()} {__builtin_simd_is_vector<__builtin_f32x4?>()} {__builtin_simd_is_vector<*__builtin_f32x4>()} {__builtin_simd_is_vector<Holder>()} {__builtin_simd_is_mask<i32>()}")
    var l: __builtin_simd_lane<f32x8> = 1.5
    var mm: __builtin_simd_mask<__builtin_u16x8> = __builtin_simd_splat<__builtin_m16x8>(true)
    var lm: __builtin_simd_lane<__builtin_m16x8> = true
    var same: __builtin_simd_mask<__builtin_m16x8> = mm
    var a: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var i: __builtin_i16x8 = [1, 2, 3, 4, 5, 6, 7, 8]
    // 462 vector lanes and 210 mask lanes; 30 vectors, 12 masks.
    // CHECK: all 6723012
    io::println(f"all {all_types()}")
    // CHECK: 1.5 true true 10 36 4 104 8 1
    io::println(f"{l} {lm} {__builtin_simd_all(same)} {hsum(a)} {hsum(i)} {only_f32(a)} {widths(a)} {widths(i)} {picked()}")
    return 0
}
