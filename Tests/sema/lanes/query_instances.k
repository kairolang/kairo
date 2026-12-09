// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A form or query whose type argument is a type parameter is typed at the
// definition by its result and checked at each instance: the lane-kind
// or type-argument error at the use that makes the instance (`nohsum`: its result type), and
// a `requires` on a lane query refuses the instance first (SC300E).

fn <V> sq(v: V) -> V {
    return __builtin_simd_sqrt(v)
}

fn <V> cnt(v: V) -> usize {
    return __builtin_simd_lane_count<V>()
}

fn <V> xr(v: V) -> __builtin_simd_lane<V> {
    return __builtin_simd_reduce_xor(v)
}

fn <V> hsum(v: V) -> __builtin_simd_lane<V> requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_reduce_add(v)
}

fn <V> nohsum(v: V) -> __builtin_simd_lane<V> {
    return __builtin_simd_reduce_add(v)
}

fn main() -> i32 {
    var i: __builtin_i32x4 = [1, 2, 3, 4]
    var f: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var ok = sq(f)
    var a = sq(i)
    var b = cnt(7)
    var c = xr(f)
    var d = hsum(3)
    var e = nohsum(4)
    return 0
}

// --- lit wiring ---
// CHECK: query_instances.k:32:13: error [SC001E]: '__builtin_simd_sqrt' is not defined for '__builtin_i32x4': it takes float lanes
// CHECK: query_instances.k:9:12: note [I900N]: in the instance made here, 'V' is '__builtin_i32x4'
// CHECK: query_instances.k:33:13: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_instances.k:13:12: note [I900N]: in the instance made here, 'V' is 'i32'
// CHECK: query_instances.k:13:12: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
// CHECK: query_instances.k:34:13: error [SC001E]: '__builtin_simd_reduce_xor' is not defined for '__builtin_f32x4': it takes integer lanes
// CHECK: query_instances.k:17:12: note [I900N]: in the instance made here, 'V' is '__builtin_f32x4'
// CHECK: query_instances.k:35:13: error [SC300E]: 'hsum<i32>' cannot be used: its 'requires' clause does not hold
// CHECK: query_instances.k:20:54: note [SC300N]: this is false for V = i32
// CHECK: query_instances.k:36:13: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_instances.k:24:8: note [I900N]: in the instance made here, 'V' is 'i32'
// CHECK: query_instances.k:24:8: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
