// RUN: { %kairo %s --type-check-only --cmax-errors=0 --error-format=basic 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// The text and fix-it of the lane operand, count, type-argument and index
// errors: a splat fix-it only for a number or a bool, a shift count that is
// no integer, a value written as a type argument, a float shuffle index, the
// ` as V` fix-it parenthesised on a compound operand, the same fix-it as a
// note at an instance, and a list literal cast that is not redundant.

fn <V, W> mx(a: V, b: W) -> V {
    return __builtin_simd_max(a, b)
}

fn operands(a: __builtin_f32x4, i: __builtin_i32x4, p: *f32, f: f32, c: __builtin_u8x16) {
    // CHECK: diag_texts.k:[[@LINE+2]]:16: error [SC066E]: '+' mixes '__builtin_f32x4' and '*f32': a scalar is not broadcast
    // CHECK-NEXT: diag_texts.k:[[@LINE+1]]:16: note [I900N]: only a number or a bool is broadcast; '*f32' is neither
    var e1 = a + p
    // CHECK: diag_texts.k:[[@LINE+2]]:16: error [SC066E]: '+' mixes '__builtin_f32x4' and 'f32': a scalar is not broadcast
    // CHECK-NEXT: fix-it:"{{.*}}diag_texts.k":{[[@LINE+1]]:18-[[@LINE+1]]:19}:"__builtin_simd_splat<__builtin_f32x4>(f)"
    var e2 = a + f
    // CHECK: diag_texts.k:[[@LINE+1]]:19: error [SC066E]: the shift count of '__builtin_i32x4' is an integer or an integer lane vector of 4 lanes of 32 bits; found 'f32'
    var e3 = i << f
    // CHECK: diag_texts.k:[[@LINE+1]]:19: error [SC066E]: the shift count of '__builtin_i32x4' is an integer or an integer lane vector of 4 lanes of 32 bits; found '__builtin_u8x16'
    var e4 = i << c
    // CHECK: diag_texts.k:[[@LINE+2]]:16: error [SC066E]: operands of '+' are different lane vector types: '__builtin_f32x4' and '__builtin_i32x4'
    // CHECK-NEXT: fix-it:"{{.*}}diag_texts.k":{[[@LINE+1]]:18-[[@LINE+1]]:23}:"(i * i) as __builtin_f32x4"
    var e5 = a + i * i
    // CHECK: diag_texts.k:[[@LINE+2]]:16: error [SC066E]: operands of '+' are different lane vector types: '__builtin_f32x4' and '__builtin_i32x4'
    // CHECK-NEXT: fix-it:"{{.*}}diag_texts.k":{[[@LINE+1]]:19-[[@LINE+1]]:19}:" as __builtin_f32x4"
    var e6 = a + i
}

fn type_args(a: __builtin_f32x4, b: __builtin_f32x4) {
    // CHECK: diag_texts.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_simd_splat' takes a type argument; '4' is a value
    // CHECK-NEXT: diag_texts.k:[[@LINE+1]]:14: note [I900N]: '__builtin_simd_splat' is written '__builtin_simd_splat<V>(x)'
    var t1 = __builtin_simd_splat<4>(1.0)
    // CHECK: diag_texts.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_simd_lane_count' needs a lane vector or mask type; 'i32' is neither
    // CHECK-NEXT: diag_texts.k:[[@LINE+1]]:14: note [I900N]: guard the generic with 'requires __builtin_simd_is_vector<V>()'
    var t2 = __builtin_simd_lane_count<i32>()
    // CHECK: diag_texts.k:[[@LINE+2]]:{{[0-9]+}}: error [SC001E]: a shuffle index is an integer constant; '2.0' is a float
    // CHECK-NOT: takes run-time indices
    var t3 = __builtin_simd_shuffle<__builtin_f32x4>(a, b, [0, 1, 2.0, 3])
}

fn casts(a: __builtin_f32x4) {
    // No slot gives the list its type: the cast does, so it is not redundant.
    var w1 = [1.0, 2.0, 3.0, 4.0] as __builtin_f32x4
    // CHECK: diag_texts.k:[[@LINE+1]]:{{[0-9]+}}: warning [SC031W]: redundant cast
    var w2: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0] as __builtin_f32x4
}

fn instance(f: __builtin_f32x4, i: __builtin_i32x4) {
    // CHECK: diag_texts.k:[[@LINE+3]]:14: error [SC066E]: operands of '__builtin_simd_max' are different lane vector types: '__builtin_f32x4' and '__builtin_i32x4'
    // CHECK: diag_texts.k:10:{{[0-9]+}}: note [I900N]: in the instance made here, 'V' is '__builtin_f32x4'
    // CHECK: diag_texts.k:10:{{[0-9]+}}: note [I900N]: convert the right operand to '__builtin_f32x4'
    var e1 = mx(f, i)
}
