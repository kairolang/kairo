// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/o1
// RUN: %FileCheck %s --check-prefix=O1 < %t.d/o1/contraction.ll
// RUN: %kairo %s --emit=llvm-ir -O2 --target=x86_64-linux-musl --mcpu=baseline --cache-dir %t.d/o2
// RUN: %FileCheck %s --check-prefix=FOLD < %t.d/o2/contraction.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu=baseline --fp-contract=off --cache-dir %t.d/off
// RUN: %FileCheck %s --check-prefix=OFF < %t.d/off/contraction.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu=baseline --fp-contract=on --cache-dir %t.d/on
// RUN: %FileCheck %s --check-prefix=ON < %t.d/on/contraction.ll
//
// Contraction follows the function: under the default a multiply
// and an add in one expression fuse where the function's own features have
// a fused multiply-add for the type, and nowhere else, so a
// `@target("avx2,fma")` function fuses in a baseline file and the baseline
// function beside it does not, lanes as scalars. What does not fuse is a
// multiply then an add wherever it is evaluated: folded, `0.1 * 10.0 - 1.0`
// is 2^-54 in the fused function and 0 in the other. A product bound in its
// own statement never fuses. `--fp-contract=off` fuses nothing; an
// explicit `on` keeps every pair fusible for the backend. A pair split for
// its function keeps `contract`, so it still fuses if inlined into a
// function that can.

// O1-LABEL: define {{.*}}@_ZN11contraction3fma{{.*}}(
// O1: call double @llvm.fmuladd.f64(
// O1-LABEL: define {{.*}}@_ZN11contraction5lanes{{.*}}(
// O1: call <2 x double> @llvm.fmuladd.v2f64(
// O1-LABEL: define {{.*}}@_ZN11contraction5split{{.*}}(
// O1-NOT: fmuladd
// O1: fmul double
// O1: fadd double
// O1-LABEL: define {{.*}}@_ZN11contraction4base{{.*}}(
// O1-NOT: fmuladd
// O1: fmul contract double
// O1: fadd contract double
// O1-LABEL: define {{.*}}@_ZN11contraction10base_lanes{{.*}}(
// O1-NOT: fmuladd
// O1: fmul contract <2 x double>
// O1: fsub contract <2 x double>

// OFF-NOT: fmuladd

// ON-LABEL: define {{.*}}@_ZN11contraction4base{{.*}}(
// ON: call double @llvm.fmuladd.f64(

@target("avx2,fma")
pub fn fma(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

@target("avx2,fma")
pub fn lanes(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2) -> __builtin_f64x2 {
    return a * b - c
}

@target("avx2,fma")
pub fn split(a: f64, b: f64, c: f64) -> f64 {
    var p = a * b
    return p + c
}

pub fn base(a: f64, b: f64, c: f64) -> f64 { return a * b + c }

pub fn base_lanes(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2) -> __builtin_f64x2 {
    return a * b - c
}

// FOLD-LABEL: define {{.*}}@_ZN11contraction10fma_folded{{.*}}(
// FOLD: ret double f0x3C90000000000000
@target("avx2,fma")
pub fn fma_folded() -> f64 {
    var a = 0.1
    return a * 10.0 - 1.0
}

// FOLD-LABEL: define {{.*}}@_ZN11contraction11base_folded{{.*}}(
// FOLD: ret double 0.000000e+00
pub fn base_folded() -> f64 {
    var a = 0.1
    return a * 10.0 - 1.0
}

fn main() -> i32 { return 0 }
