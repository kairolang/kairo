// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A nullable's `==`, `!=` and `===` compare the values with `==`, which on
// lane vectors gives a mask, not a `bool`: a bound that needs `==` giving
// `bool` is not met. The null test and a comparison with `null`
// stay valid.

fn f(o: __builtin_f32x4?, p: __builtin_f32x4?, v: __builtin_f32x4, m: __builtin_m32x4?, q: *__builtin_i32x4?, r: *__builtin_i32x4?) -> bool {
    // CHECK: nullable_eq.k:[[@LINE+2]]:10: error [SC066E]: no 'op ==' on '__builtin_f32x4?': '==' on '__builtin_f32x4' compares lanes and gives a mask, not 'bool'
    // CHECK-NEXT: nullable_eq.k:[[@LINE+1]]:8: note [I900N]: unwrap both sides, compare with '==' and reduce with '__builtin_simd_all'
    if o == p {
        return true
    }

    // CHECK: nullable_eq.k:[[@LINE+1]]:10: error [SC066E]: no 'op !=' on '__builtin_f32x4?'
    if o != p {
        return true
    }

    // CHECK: nullable_eq.k:[[@LINE+1]]:10: error [SC066E]: no 'op ===' on '__builtin_f32x4?'
    if o === p {
        return true
    }

    // CHECK: nullable_eq.k:[[@LINE+1]]:10: error [SC066E]: no 'op ==' on '__builtin_m32x4?'
    if m == m {
        return true
    }

    // CHECK: nullable_eq.k:[[@LINE+1]]:10: error [SC066E]: no 'op ===' on '*__builtin_i32x4?'
    if q === r {
        return true
    }

    if o == null || !p? || q == r {
        return false
    }

    return __builtin_simd_all(unwrap!(o) == v)
}
