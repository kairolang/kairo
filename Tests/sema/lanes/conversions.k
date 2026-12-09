// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not=error
//
// `as` on lane vectors and masks is a per-lane value conversion at one
// lane count; construction is a list literal of N elements or a
// splat; a lane is no object; no constant pattern.
// Refused: a lane address, a bad `as`, a bitcast of a mask, a wrong literal count, a constructor call, a constant pattern, a constant index out of range (SC291E).

fn accepted(a: __builtin_f32x4, i: __builtin_i32x4, m: __builtin_m32x4, b: __builtin_u8x16) {
    var x1: __builtin_i32x4 = a as __builtin_i32x4
    var x2: __builtin_f64x4 = i as __builtin_f64x4
    var x3: __builtin_u32x16 = b as __builtin_u32x16
    var x4: __builtin_i32x4 = m as __builtin_i32x4
    var x5: __builtin_m64x4 = m as __builtin_m64x4
    var x6: __builtin_m32x4 = i as __builtin_m32x4
    var x7: __builtin_u32x4 = __builtin_bitcast<__builtin_u32x4, __builtin_f32x4>(a)
    var l: __builtin_f32x4 = [1.0, 2.0, 3.0, 4.0]
    var ml: __builtin_m32x4 = [true, false, true, false]
    var z: __builtin_f32x4
    var p: *__builtin_f32x4 = &a
    var c: *const __builtin_f32x4 = p
    a[0] = 1.0
    a[3] += 2.0
    i[1]++
    var f: f32 = a[2]
    var t: bool = m[0]
}

fn refused(a: __builtin_f32x4, i: __builtin_i32x4, m: __builtin_m32x4) {
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC027E]: cannot convert '__builtin_i32x4' to '__builtin_i64x2': 4 lanes and 2 lanes
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: '__builtin_bitcast' reinterprets the bits of same-size types
    var e1 = i as __builtin_i64x2
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC027E]: cannot convert 'f64' to '__builtin_f32x4'
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: write '__builtin_simd_splat<__builtin_f32x4>(x)'
    var e2 = 1.0 as __builtin_f32x4
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC027E]: cannot convert '__builtin_f32x4' to 'f32'
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: read one lane with 'v[i]'
    var e3 = a as f32
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC027E]: cannot convert '__builtin_m32x4' to '__builtin_f32x4': a mask converts to integer lanes only
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: pick lanes with '__builtin_simd_select', or convert through '__builtin_i32x4'
    var e4 = m as __builtin_f32x4
    // CHECK: conversions.k:[[@LINE+1]]:31: error [SC001E]: '__builtin_f32x4' has 4 lanes; the literal has 3 elements
    var e5: __builtin_f32x4 = [1.0, 2.0, 3.0]
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC001E]: '__builtin_f32x4' has no constructor
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: write a list literal, or '__builtin_simd_splat<__builtin_f32x4>(x)'
    var e6 = __builtin_f32x4(1.0, 2.0, 3.0, 4.0)
    // CHECK: conversions.k:[[@LINE+2]]:14: error [SC001E]: a lane of '__builtin_f32x4' has no address
    // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: take '&v', or copy the lane into a variable
    var e7 = &a[1]
    // CHECK: conversions.k:[[@LINE+1]]:16: error [SC291E]: index 4 is out of range for '__builtin_f32x4', which has 4 lanes
    var e8 = a[4]
    // CHECK: conversions.k:[[@LINE+1]]:14: error [SC001E]: '__builtin_bitcast' does not take a mask; write 'm as __builtin_i32x4'
    var e9 = __builtin_bitcast<__builtin_i32x4, __builtin_m32x4>(m)
}

fn patterns(a: __builtin_f32x4) -> i32 {
    match a {
        // CHECK: conversions.k:[[@LINE+2]]:14: error [SC001E]: a value of type '__builtin_f32x4' cannot be matched against a constant pattern
        // CHECK: conversions.k:[[@LINE+1]]:14: note [I900N]: compare with '==' and reduce with '__builtin_simd_all'
        case 1.0 { return 1 }
        default { return 0 }
    }
}
