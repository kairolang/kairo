// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// A mask has no default value, as `bool` has none: the definite-assignment
// rules apply. A lane vector declared without an initializer is all
// zeros and may be read at once.

// CHECK: mask_default.k:[[@LINE+2]]:8: error [SC371E]: 'Holder' declares no constructor, so field 'm' needs a default, and '__builtin_m8x16' has no zero state: each lane is true or false, as a 'bool' is
// CHECK: mask_default.k:[[@LINE+2]]:5: note [SC371N]: 'm' is declared here without an initializer
struct Holder {
    var m: __builtin_m8x16
}

fn read() -> bool {
    var z: __builtin_f32x4
    var m: __builtin_m32x4
    // CHECK: mask_default.k:[[@LINE+2]]:12: error [SC179E]: 'm' is used before it is initialized
    // CHECK: mask_default.k:[[@LINE-2]]:9: note [SC179N]: 'm' is declared here without an initializer, and '__builtin_m32x4' has no zero state
    return m[0] || z[0] == 0.0
}

fn later(c: bool) -> u64 {
    var m: __builtin_m64x2
    if c {
        m = __builtin_simd_splat<__builtin_m64x2>(true)
    } else {
        m = __builtin_simd_splat<__builtin_m64x2>(false)
    }

    return __builtin_simd_bitmask(m)
}
