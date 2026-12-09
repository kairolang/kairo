// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The two queries that name a type in a type position: the lane
// type or mask of one of the 42 types; any other type is a type-argument error, any
// other `__builtin_simd_` name is a value there or unknown (R020E),
// and the type argument is written.

struct Holder {
    var v: __builtin_f32x4
}

fn types() {
    var t1: __builtin_simd_lane<i32> = 1
    var t2: __builtin_simd_mask<[f32; 4]> = 1
    var t3: __builtin_simd_lane<Holder> = 1
    var t4: __builtin_simd_lane_count<__builtin_f32x4> = 1
    var t5: __builtin_simd_foo<__builtin_f32x4> = 1
    var t6: __builtin_simd_lane = 1
    var t7: __builtin_simd_mask<__builtin_f32x4, i32> = 1
}

// --- lit wiring ---
// CHECK: query_types.k:13:13: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_types.k:13:13: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_types.k:14:13: error [SC001E]: '__builtin_simd_mask' needs a lane vector or mask type; '[f32; 4]' is neither
// CHECK: query_types.k:14:13: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_types.k:15:13: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'Holder' is neither
// CHECK: query_types.k:15:13: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_types.k:16:13: error [SC001E]: '__builtin_simd_lane_count' is a value and cannot be used as a type
// CHECK: query_types.k:17:13: error [R020E]: unknown intrinsic '__builtin_simd_foo'
// CHECK: query_types.k:17:13: note [I900N]: the forms are splat, select, any, all, bitmask, min, max, abs, sqrt, fma, reduce_add, reduce_mul, reduce_min, reduce_max, reduce_and, reduce_or, reduce_xor, shuffle, lookup, is_vector, is_mask, lane_count, lane and mask
// CHECK: query_types.k:18:13: error [SC001E]: '__builtin_simd_lane' is written '__builtin_simd_lane<T>'
// CHECK: query_types.k:19:13: error [SC001E]: '__builtin_simd_mask' is written '__builtin_simd_mask<T>'
