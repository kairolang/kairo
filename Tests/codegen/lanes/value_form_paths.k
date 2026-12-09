// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu baseline --cache-dir %t.d/base
// RUN: %FileCheck %s --check-prefixes=CHECK,BASE --implicit-check-not=@fma --implicit-check-not=@sqrt --implicit-check-not=@fminimum --implicit-check-not=@fmaximum < %t.d/base/value_form_paths.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu haswell --cache-dir %t.d/hsw
// RUN: %FileCheck %s --check-prefixes=CHECK,HSW --implicit-check-not=@fma --implicit-check-not=@sqrt --implicit-check-not=@fminimum --implicit-check-not=@fmaximum < %t.d/hsw/value_form_paths.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu baseline --fp-model=fast --cache-dir %t.d/fast
// RUN: %FileCheck %s --check-prefix=FAST --implicit-check-not=@fma < %t.d/fast/value_form_paths.ll
//
// The backend form of each lane value form: the
// instruction where the function's features have it, else the software
// path, which never leaves a library call. `fma` is never a multiply and
// an add, under any fp-model; the float reductions are a tree of
// shuffles and adds, never the backend's reduction.

// CHECK-LABEL: define {{.*}}@{{.*}}fused
// BASE-NOT: @llvm.fma
// BASE-NOT: @llvm.fmuladd
// HSW: call {{.*}}@llvm.fma.v2f64
// CHECK: ret
pub fn fused(a: __builtin_f64x2, b: __builtin_f64x2, c: __builtin_f64x2) -> __builtin_f64x2 {
    return __builtin_simd_fma(a, b, c)
}

// An `@target` function in a baseline file uses the instruction; the
// function beside it does not.
// CHECK-LABEL: define {{.*}}@{{.*}}fused_avx2
// CHECK: call {{.*}}@llvm.fma.v4f32
// CHECK: ret
@target("avx2,fma")
pub fn fused_avx2(a: *__builtin_f32x4) {
    *a = __builtin_simd_fma(*a, *a, *a)
}

// CHECK-LABEL: define {{.*}}@{{.*}}roots
// CHECK: call {{.*}}@llvm.sqrt.v4f32
// CHECK: ret
pub fn roots(a: __builtin_f32x4) -> __builtin_f32x4 {
    return __builtin_simd_sqrt(a)
}

// CHECK-LABEL: define {{.*}}@{{.*}}least
// CHECK: call {{.*}}@llvm.minimum.v4f32
// CHECK: ret
pub fn least(a: __builtin_f32x4, b: __builtin_f32x4) -> __builtin_f32x4 {
    return __builtin_simd_min(a, b)
}

// CHECK-LABEL: define {{.*}}@{{.*}}total
// CHECK-NOT: llvm.vector.reduce.fadd
// CHECK: shufflevector
// CHECK: fadd
// CHECK: ret float
pub fn total(a: *__builtin_f32x8) -> f32 {
    return __builtin_simd_reduce_add(*a)
}

// CHECK-LABEL: define {{.*}}@{{.*}}itotal
// CHECK: call {{.*}}@llvm.vector.reduce.add.v4i32
// CHECK: ret
pub fn itotal(a: __builtin_i32x4) -> i32 {
    return __builtin_simd_reduce_add(a)
}

// CHECK-LABEL: define {{.*}}@{{.*}}table
// BASE-NOT: pshuf.b
// HSW: call {{.*}}@llvm.x86.ssse3.pshuf.b.128
// CHECK: ret
pub fn table(t: __builtin_u8x16, i: __builtin_u8x16) -> __builtin_u8x16 {
    return __builtin_simd_lookup(t, i)
}

// FAST-LABEL: define {{.*}}@{{.*}}fused
// FAST-NOT: fmul
// FAST-NOT: @llvm.fmuladd
// FAST: ret
