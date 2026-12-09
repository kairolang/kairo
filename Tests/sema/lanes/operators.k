// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// Operator typing of lane vectors and masks: what
// each lane kind has, the result types, a shift's scalar or vector count,
// and the refusals with their notes.

fn accepted(a: __builtin_f32x4, i: __builtin_i32x4, u: __builtin_u32x4, n: u8) -> __builtin_m32x4 {
    var s: __builtin_f32x4 = a + a - a * a / a
    var t: __builtin_f32x4 = -a + (+a)
    var w: __builtin_i32x4 = i + i - i * i
    var b: __builtin_i32x4 = (i & i) | (i ^ ~i)
    var sh: __builtin_i32x4 = (i << 3) >> n
    var sv: __builtin_i32x4 = i << u
    var x = u >> i
    var m: __builtin_m32x4 = a < a
    var mu: __builtin_m32x4 = u >= u
    var mm: __builtin_m32x4 = (m & mu) | (m ^ ~mu)
    var me: __builtin_m32x4 = (m == mu) != m
    s += a
    i <<= 2
    m &= mu
    return mm
}

fn refused(a: __builtin_f32x4, i: __builtin_i32x4, u: __builtin_u32x4, m: __builtin_m32x4, d: __builtin_f64x2) {
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC067E]: operator '%' is not defined for '__builtin_f32x4'
    // CHECK: operators.k:[[@LINE+1]]:16: note [I900N]: float lanes have no '%'
    var e1 = a % a
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC067E]: operator '/' is not defined for '__builtin_i32x4'
    // CHECK: operators.k:[[@LINE+1]]:16: note [I900N]: integer lanes have no '/' or '%'
    var e2 = i / i
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC067E]: operator '&' is not defined for '__builtin_f32x4'
    // CHECK: operators.k:[[@LINE+1]]:16: note [I900N]: float lanes have no bitwise operators; '__builtin_bitcast' gives the bits
    var e3 = a & a
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC066E]: operands of '+' are different lane vector types: '__builtin_i32x4' and '__builtin_u32x4'
    // CHECK: fix-it:"{{.*}}operators.k":{[[@LINE+1]]:19-[[@LINE+1]]:19}:" as __builtin_i32x4"
    var e4 = i + u
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC066E]: '*' mixes '__builtin_f32x4' and 'f64': a scalar is not broadcast
    // CHECK: fix-it:"{{.*}}operators.k":{[[@LINE+1]]:18-[[@LINE+1]]:21}:"__builtin_simd_splat<__builtin_f32x4>(2.0)"
    var e5 = a * 2.0
    // CHECK: operators.k:[[@LINE+1]]:16: error [SC066E]: operands of '+' are different lane vector types: '__builtin_f32x4' and '__builtin_f64x2'
    var e6 = a + d
    // CHECK: operators.k:[[@LINE+1]]:19: error [SC066E]: the shift count of '__builtin_i32x4' is an integer or an integer lane vector of 4 lanes of 32 bits; found '__builtin_f32x4'
    var e7 = i << a
    // CHECK: operators.k:[[@LINE+2]]:16: error [SC067E]: operator '&&' is not defined for '__builtin_m32x4'
    // CHECK: operators.k:[[@LINE+1]]:16: note [I900N]: '&&', '||' and '!' need a 'bool': reduce the mask with '__builtin_simd_any' or '__builtin_simd_all'
    var e8 = m && m
    // CHECK: operators.k:[[@LINE+2]]:14: error [SC067E]: operator '!' is not defined for '__builtin_m32x4'
    // CHECK: operators.k:[[@LINE+1]]:14: note [I900N]: '&&', '||' and '!' need a 'bool'
    var e9 = !m
    // CHECK: operators.k:[[@LINE+2]]:17: error [SC067E]: operator '+' is not defined for '__builtin_m32x4'
    // CHECK: operators.k:[[@LINE+1]]:17: note [I900N]: a mask has '&', '|', '^', '~', '==' and '!=' only
    var e10 = m + m
    // CHECK: operators.k:[[@LINE+1]]:17: error [SC067E]: operator '<' is not defined for '__builtin_m32x4'
    var e11 = m < m
    // CHECK: operators.k:[[@LINE+2]]:17: error [SC067E]: operator '^^' is not defined for '__builtin_f32x4'
    // CHECK: operators.k:[[@LINE+1]]:17: note [I900N]: '<=>', '===', '^^' and 'in' are not defined for lane vectors
    var e12 = a ^^ a
    // CHECK: operators.k:[[@LINE+2]]:6: error [SC067E]: operator '++' is not defined for '__builtin_i32x4'
    // CHECK: operators.k:[[@LINE+1]]:6: note [I900N]: '++' and '--' work on one lane ('v[i]++')
    i++
}

fn conditions(a: __builtin_f32x4) {
    // CHECK: operators.k:[[@LINE+3]]:8: error [SC084E]: a lane comparison gives '__builtin_m32x4', not 'bool'
    // CHECK: fix-it:"{{.*}}operators.k":{[[@LINE+2]]:8-[[@LINE+2]]:14}:"__builtin_simd_all(a == a)"
    // CHECK: operators.k:[[@LINE+1]]:8: note [I900N]: '__builtin_simd_any' is true when some lane is
    if a == a { }
    // CHECK: operators.k:[[@LINE+1]]:11: error [SC084E]: a lane comparison gives '__builtin_m32x4', not 'bool'
    while a < a { }
}

fn shifts(i: __builtin_i32x4, b: __builtin_u8x16) {
    // CHECK: operators.k:[[@LINE+1]]:19: error [SC262E]: shift count 32 is not below the width of 'i32' (32 bits)
    var e1 = i << 32
    // CHECK: operators.k:[[@LINE+1]]:19: error [SC262E]: shift count -1 is negative
    var e2 = i >> -1
    // CHECK: operators.k:[[@LINE+1]]:19: error [SC066E]: the shift count of '__builtin_i32x4' is an integer or an integer lane vector of 4 lanes of 32 bits; found '__builtin_u8x16'
    var e3 = i << b
}
