// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu haswell --cache-dir %t.d/fma
// RUN: %FileCheck %s --check-prefix=FMA < %t.d/fma/contraction.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu baseline --cache-dir %t.d/base
// RUN: %FileCheck %s --check-prefix=SPLIT < %t.d/base/contraction.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu haswell --fp-contract off --cache-dir %t.d/off
// RUN: %FileCheck %s --check-prefix=SPLIT < %t.d/off/contraction.ll
//
// Lane operators contract as the scalars of the file do: a
// multiply feeding a subtract in one expression is the fusible form where
// the level has a fused multiply-add, a multiply then a subtract where it
// has none or under `--fp-contract=off`, and a product bound in its own
// statement is never fused. The scalar beside each is the reference.

// FMA-LABEL: define {{.*}}@{{.*}}fused
// FMA: call <2 x double> @llvm.fmuladd.v2f64
// SPLIT-LABEL: define {{.*}}@{{.*}}fused
// SPLIT: fmul <2 x double>
// SPLIT: fsub <2 x double>
pub fn fused(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2) -> __builtin_f64x2 {
    return a * b - c
}

// FMA-LABEL: define {{.*}}@{{.*}}split
// FMA: fmul <2 x double>
// FMA: fsub <2 x double>
pub fn split(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2) -> __builtin_f64x2 {
    var p = a * b
    return p - c
}

// FMA-LABEL: define {{.*}}@{{.*}}scalar
// FMA: call double @llvm.fmuladd.f64
// SPLIT-LABEL: define {{.*}}@{{.*}}scalar
// SPLIT: fmul double
// SPLIT: fsub double
pub fn scalar(a: f64, b: f64, c: f64) -> f64 {
    return a * b - c
}
