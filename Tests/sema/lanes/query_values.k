// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The lane queries in a value position: `__builtin_simd_lane` and
// `__builtin_simd_mask` name types, `lane_count` needs one of the
// 42 types (else a type-argument error; never a nullable, a pointer, an array or a record
// holding a vector), and the argument count.

struct Holder {
    var v: __builtin_f32x4
}

fn values(a: __builtin_f32x4) {
    var e1 = __builtin_simd_lane<__builtin_f32x4>()
    var e2 = __builtin_simd_mask
    var e3 = __builtin_simd_lane_count<i32>()
    var e4 = __builtin_simd_lane_count<[f32; 4]>()
    var e5 = __builtin_simd_lane_count<__builtin_f32x4?>()
    var e6 = __builtin_simd_lane_count<*__builtin_f32x4>()
    var e7 = __builtin_simd_lane_count<Holder>()
    var e8 = __builtin_simd_lane_count()
    var e9 = __builtin_simd_is_vector<i32>(a)
    var e10 = __builtin_simd_is_mask()
}

// --- lit wiring ---
// CHECK: query_values.k:13:14: error [SC001E]: '__builtin_simd_lane' names a type and cannot be used as a value
// CHECK: query_values.k:14:14: error [SC001E]: '__builtin_simd_mask' names a type and cannot be used as a value
// CHECK: query_values.k:15:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_values.k:15:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_values.k:16:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; '[f32; 4]' is neither
// CHECK: query_values.k:16:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_values.k:17:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; '__builtin_f32x4?' is neither
// CHECK: query_values.k:17:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_values.k:18:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; '*__builtin_f32x4' is neither
// CHECK: query_values.k:18:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_values.k:19:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; 'Holder' is neither
// CHECK: query_values.k:19:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_values.k:20:14: error [SC001E]: '__builtin_simd_lane_count' is written '__builtin_simd_lane_count<T>()'
// CHECK: query_values.k:21:14: error [SC001E]: '__builtin_simd_is_vector' takes no arguments; found 1
// CHECK: query_values.k:22:15: error [SC001E]: '__builtin_simd_is_mask' is written '__builtin_simd_is_mask<T>()'
