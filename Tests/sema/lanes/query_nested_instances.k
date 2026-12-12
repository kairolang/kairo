// RUN: { %kairo %s --type-check-only --cmax-errors=0 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// `__builtin_simd_lane<V>` and `__builtin_simd_mask<V>` nested in a type (a
// pointer target, an array element, a nullable, a tuple, a function value's
// signature, a container's element, a result) are checked at
// each instance as a top-level one is: an instance where V is no lane type
// is an error at the use that makes it. The lane instances pass.

fn <V> ptr_local(x: V) -> i32 {
    var p: unsafe *__builtin_simd_lane<V>
    return 0
}

fn <V> arr_local(x: V) -> i32 {
    var t: [__builtin_simd_lane<V>; 2]
    return 0
}

fn <V> opt_local(x: V) -> i32 {
    var o: __builtin_simd_mask<V>? = null
    return 0
}

fn <V> tuple_result(x: V) -> (i32, [__builtin_simd_mask<V>; 1])? {
    return null
}

fn <V> fn_local(x: V) -> i32 {
    var f: fn(__builtin_simd_lane<V>) -> i32
    return 0
}

fn <V> list_local(x: V) -> i32 {
    var l: [__builtin_simd_lane<V>]
    return 0
}

fn main() -> i32 {
    var f:   __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var ok1                  = ptr_local(f)
    var ok2                  = arr_local(f)
    var ok3                  = opt_local(f)
    var ok4?                 = tuple_result(f)
    var ok5                  = fn_local(f)
    var ok6                  = list_local(f)
    var e1                   = ptr_local(2 as i32)
    var e2                   = arr_local(1 as i32)
    var e3                   = opt_local(1 as i32)
    var e4                   = tuple_result(1 as i32)
    var e5                   = fn_local(1 as i32)
    var e6                   = list_local(1 as i32)
    return 0
}

// --- lit wiring ---
// CHECK: query_nested_instances.k:46:32: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_nested_instances.k:47:32: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_nested_instances.k:48:32: error [SC001E]: '__builtin_simd_mask' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_nested_instances.k:49:32: error [SC001E]: '__builtin_simd_mask' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_nested_instances.k:50:32: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
// CHECK: query_nested_instances.k:51:32: error [SC001E]: '__builtin_simd_lane' needs a lane vector or mask type; 'i32' is neither
