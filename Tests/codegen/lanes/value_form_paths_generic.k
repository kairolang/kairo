// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu baseline --cache-dir %t.d/base
// RUN: %FileCheck %s --check-prefix=CHECK --implicit-check-not=@llvm.fma --implicit-check-not=pshuf < %t.d/base/value_form_paths_generic.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=x86_64-linux-musl --mcpu haswell --cache-dir %t.d/hsw
// RUN: %FileCheck %s --check-prefixes=CHECK,HSW < %t.d/hsw/value_form_paths_generic.ll
// RUN: %kairo %s --emit=llvm-ir -O1 --target=armv7-linux-musleabihf --mcpu cortex-a15 --mfeatures=+vfp4,+vfp4d16,+vfp4d16sp,+vfp4sp,+fp16 --cache-dir %t.d/arm
// RUN: %FileCheck %s --check-prefix=ARM --implicit-check-not=@llvm.fma.v4f32 --implicit-check-not=@llvm.sqrt.v4f32 --implicit-check-not=@llvm.minimum.v4f32 < %t.d/arm/value_form_paths_generic.ll
//
// A lane form written in a generic body takes the path its instance's
// lane type has under the features of the function, as the same form
// written on the concrete type does: f32 and f64 instances of one body
// each get their instruction. On 32-bit ARM with Advanced SIMD, whose
// vector unit flushes subnormals, f32 square root, and fused multiply-add
// where the CPU fuses (VFPv4), run per lane on the scalar unit, never as
// the vector instruction. The armv7 default FPU is VFPv3 and `-fp16`
// takes VFPv4 back out, so the run names all of them.

fn <V> gsqrt(a: V) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_sqrt(a)
}

fn <V> gfma(a: V, b: V, c: V) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_fma(a, b, c)
}

fn <V> gmin(a: V, b: V) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_min(a, b)
}

fn <V> gredmin(a: V) -> __builtin_simd_lane<V> requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_reduce_min(a)
}

fn <V, X> glookup(t: V, i: X) -> V requires __builtin_simd_is_vector<V>() {
    return __builtin_simd_lookup(t, i)
}

// CHECK-DAG: call {{.*}}@llvm.sqrt.v4f32
// CHECK-DAG: call {{.*}}@llvm.sqrt.v2f64
// CHECK-DAG: call {{.*}}@llvm.minimum.v4f32
// CHECK-DAG: call {{.*}}@llvm.vector.reduce.fminimum.v4f32
// HSW-DAG: call {{.*}}@llvm.fma.v4f32
// HSW-DAG: call {{.*}}@llvm.fma.v2f64
// HSW-DAG: call {{.*}}@llvm.x86.ssse3.pshuf.b.128
// ARM-DAG: call {{.*}}float @llvm.sqrt.f32(
// ARM-DAG: call {{.*}}float @llvm.fma.f32(
pub fn use(a: __builtin_f32x4, d: __builtin_f64x2, i: __builtin_i32x4) -> f32 {
    var s  = gsqrt(a)
    var sd = gsqrt(d)
    var f  = gfma(a, a, a)
    var fd = gfma(d, d, d)
    var m  = gmin(a, s)
    var mi = gmin(i, i)
    return s[0] + f[0] + m[0] + gredmin(a) + ((sd[0] + fd[0]) as f32) + (mi[0] as f32)
}

// A 16-byte table takes the byte shuffle where the function has it; the
// same body at another shape is the guarded lane loop.
pub fn tables(t: __builtin_u8x16, k: __builtin_u8x16, w: __builtin_i32x4) -> u8 {
    var r = glookup(t, k)
    var q = glookup(w, w)
    return r[0] + (q[0] as u8)
}
