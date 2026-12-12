// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// An imported GNU or ext vector typedef of a lane shape at its natural
// alignment is the lane type: its values have the lane operators and lane
// reads, and a lane vector is passed where the header wants the typedef. An
// under-aligned typedef of the same vector is its own opaque type: a pointer
// to the lane type does not convert to a pointer to it, and it has no lane
// operators. A vector of plain `char` stays opaque.

ffi "c" import "vector_lane_import.h"

fn accepted(q: unsafe *const __builtin_i64x2) -> i64 {
    var a: __builtin_i64x2 = vli_mk()
    var f: __builtin_f32x4 = vli_mkf()
    var s                  = a + vli_mk()
    var g                  = f * f
    var b                  = vli_load_aligned(q)
    var u                  = vli_load(unsafe (q as unsafe *const vli_v2di_u))
    var w = __builtin_bitcast<__builtin_i64x2, vli_v2di_u>(
        unsafe *(q as unsafe *const vli_v2di_u),
    )

    return s[0] + b[1] + u[0] + w[1] + (g[2] as i64)
}

fn refused(q: unsafe *const __builtin_i64x2, x: vli_v2di_u, c: vli_c16) {
    // CHECK: vector_lane_import.k:[[@LINE+1]]:{{[0-9]+}}: error [SC063E]: no matching overload for call to 'vli_load'
    var e1 = vli_load(q)
    // CHECK: vector_lane_import.k:[[@LINE+1]]:{{[0-9]+}}: error [SC066E]: no operator '+' for operands
    var e2 = x + x
    // CHECK: vector_lane_import.k:[[@LINE+1]]:{{[0-9]+}}: error [SC066E]: no operator '+' for operands
    var e3 = c + c
}
