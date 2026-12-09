// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe
// RUN: %t.exe | %FileCheck %s
//
// Lane vectors and masks as eval values: bindings, an `eval fn`'s
// parameters, locals and result, `eval e` and a requires predicate all
// evaluate. No lane is refused for its value: division by zero of either
// sign, 0/0, inf - inf, 0 * inf and NaN + 1 give the infinity or a NaN
// lane, and the other lanes are right. A lane result feeds scalar
// eval code. Subnormals are exact, `__builtin_simd_fma` rounds
// once and `a * b - c` twice, sqrt is correctly rounded.
// Moves keep every bit of a NaN; `-` and abs change only its sign
// Integer lanes wrap and shift as at run time. A NaN made by
// arithmetic is checked only as a NaN.

import std::io

type F4 = __builtin_f32x4
type D2 = __builtin_f64x2
type U4 = __builtin_u32x4
type I4 = __builtin_i32x4
type M4 = __builtin_m32x4

eval A: F4 = [1.0, -1.0, 0.0, 2.0]
eval Z: F4 = __builtin_simd_splat<F4>(0.0)
eval Q: F4 = A / Z
eval QN: F4 = A / -Z
eval DIFF: F4 = Q - Q
eval PROD: F4 = Z * Q
eval PLUS: F4 = DIFF + __builtin_simd_splat<F4>(1.0)
eval MN: F4 = [6.0, 1.0, 0.0, -3.0]
eval MD: F4 = [2.0, 0.0, 0.0, 0.0]
eval MIX: F4 = MN / MD

// a lane result fed to scalar eval
eval S: f32 = __builtin_simd_reduce_add(PROD)
eval Y: f32 = S + 1.0
eval W: f32 = A[0] / 0.0
eval N: f32 = 0.0 / 0.0

// subnormals: a subnormal result, a subnormal operand
eval SUB: F4 = __builtin_simd_splat<F4>(1.0e-38) * __builtin_simd_splat<F4>(0.01)
eval SA: D2 = [4.9406564584124654e-324, 2.2250738585072014e-308]
eval SB: D2 = [3.0, 0.5]
eval SUBOP: D2 = SA * SB

// fma rounds once; a multiply then a subtract rounds twice in eval
eval POINT: D2 = __builtin_simd_splat<D2>(0.1)
eval TEN: D2 = __builtin_simd_splat<D2>(10.0)
eval ONE: D2 = __builtin_simd_splat<D2>(1.0)
eval FUSED: D2 = __builtin_simd_fma(POINT, TEN, -ONE)
eval TWICE: D2 = POINT * TEN - ONE
eval RA: D2 = [2.0, -0.0]
eval RB: D2 = [-1.0, 4.9406564584124654e-324]
eval ROOT: D2 = __builtin_simd_sqrt(RA)
eval ROOT2: D2 = __builtin_simd_sqrt(RB)

// NaN bits through moves
eval BITS: U4 = [0x7FC12345, 0xFFC00001, 0x7F800001, 0x3F800000]
eval NANS: F4 = __builtin_bitcast<F4, U4>(BITS)
eval TRUE4: M4 = __builtin_simd_splat<M4>(true)
eval SEL: U4 = __builtin_bitcast<U4, F4>(__builtin_simd_select(TRUE4, NANS, A))
eval SHUF: U4 = __builtin_bitcast<U4, F4>(__builtin_simd_shuffle<F4>(A, NANS, [7, 6, 5, 4]))
eval IDX: U4 = [2, 0, 1, 9]
eval LOOK: U4 = __builtin_bitcast<U4, F4>(__builtin_simd_lookup(NANS, IDX))
eval NEG: U4 = __builtin_bitcast<U4, F4>(-NANS)
eval ABS: U4 = __builtin_bitcast<U4, F4>(__builtin_simd_abs(NANS))

// integer lanes
eval IMAX: I4 = __builtin_simd_splat<I4>(2147483647)
eval IMIN: I4 = __builtin_simd_splat<I4>(-2147483647 - 1)
eval WRAP: I4 = IMAX + __builtin_simd_splat<I4>(1)
eval WRAP2: I4 = IMIN * __builtin_simd_splat<I4>(-1)
eval IABS: I4 = __builtin_simd_abs(IMIN)
eval CL: I4 = [0, 31, 32, 40]
eval CR: I4 = [1, 31, 32, -1]
eval SHL: I4 = __builtin_simd_splat<I4>(1) << CL
eval SHR: I4 = IMIN >> CR
eval SHS: I4 = __builtin_simd_splat<I4>(3) << 4
eval RSUM: i32 = __builtin_simd_reduce_add(IMAX)

eval fn scaled(v: F4, k: f32) -> F4 {
    var r = v
    r *= __builtin_simd_splat<F4>(k)
    r[3] /= 0.0
    return r
}

eval SCALED: F4 = scaled(A, 3.0)

fn guarded() -> i32 requires __builtin_simd_all(A == A) {
    return 4
}

fn main() -> i32 {
    // CHECK: div inf -inf true inf
    io::println(f"div {Q[0]} {Q[1]} {Q[2] != Q[2]} {Q[3]}")
    // CHECK: negdiv -inf inf true -inf
    io::println(f"negdiv {QN[0]} {QN[1]} {QN[2] != QN[2]} {QN[3]}")
    // CHECK: nan-lanes true true true true
    io::println(f"nan-lanes {DIFF[0] != DIFF[0]} {DIFF[3] != DIFF[3]} {PROD[0] != PROD[0]} {PLUS[1] != PLUS[1]}")
    // CHECK: mixed 3 inf true -inf
    io::println(f"mixed {MIX[0]} {MIX[1]} {MIX[2] != MIX[2]} {MIX[3]}")
    // CHECK: scalar true true inf true
    io::println(f"scalar {S != S} {Y != Y} {W} {N != N}")
    // CHECK: sub 0x116c2 1e-40
    io::println(f"sub {__builtin_bitcast<U4, F4>(SUB)[0]:#x} {SUB[1]}")
    // CHECK: subop 1.5e-323 1.1125369292536007e-308
    io::println(f"subop {SUBOP[0]} {SUBOP[1]}")
    // CHECK: fma 5.551115123125783e-17 0
    io::println(f"fma {FUSED[0]} {TWICE[0]}")
    // CHECK: sqrt 1.4142135623730951 -0 true 2.2227587494850775e-162
    io::println(f"sqrt {ROOT[0]} {ROOT[1]} {ROOT2[0] != ROOT2[0]} {ROOT2[1]}")
    // CHECK: sel 0x7fc12345 0xffc00001 0x7f800001 0x3f800000
    io::println(f"sel {SEL[0]:#x} {SEL[1]:#x} {SEL[2]:#x} {SEL[3]:#x}")
    // CHECK: shuf 0x3f800000 0x7f800001 0xffc00001 0x7fc12345
    io::println(f"shuf {SHUF[0]:#x} {SHUF[1]:#x} {SHUF[2]:#x} {SHUF[3]:#x}")
    // CHECK: look 0x7f800001 0x7fc12345 0xffc00001 0x0
    io::println(f"look {LOOK[0]:#x} {LOOK[1]:#x} {LOOK[2]:#x} {LOOK[3]:#x}")
    // CHECK: neg 0xffc12345 0x7fc00001 0xff800001 0xbf800000
    io::println(f"neg {NEG[0]:#x} {NEG[1]:#x} {NEG[2]:#x} {NEG[3]:#x}")
    // CHECK: abs 0x7fc12345 0x7fc00001 0x7f800001 0x3f800000
    io::println(f"abs {ABS[0]:#x} {ABS[1]:#x} {ABS[2]:#x} {ABS[3]:#x}")
    // CHECK: wrap -2147483648 -2147483648 -2147483648
    io::println(f"wrap {WRAP[0]} {WRAP2[1]} {IABS[2]}")
    // CHECK: shifts 1 -2147483648 1 256 -1073741824 -1 -2147483648 -1 48
    io::println(f"shifts {SHL[0]} {SHL[1]} {SHL[2]} {SHL[3]} {SHR[0]} {SHR[1]} {SHR[2]} {SHR[3]} {SHS[0]}")
    // CHECK: rsum -4
    io::println(f"rsum {RSUM}")
    // CHECK: fn 3 -3 0 inf
    io::println(f"fn {SCALED[0]} {SCALED[1]} {SCALED[2]} {SCALED[3]}")
    var e = eval (A / Z)
    // CHECK: eval-expr inf true
    io::println(f"eval-expr {e[0]} {e[2] != e[2]}")
    // CHECK: requires 4
    io::println(f"requires {guarded()}")
    return 0
}
