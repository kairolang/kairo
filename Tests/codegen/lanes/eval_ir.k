// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir --cache-dir %t.d/x64 && %FileCheck %s < %t.d/x64/eval_ir.ll
// RUN: %if sysroot-aarch64-linux-musl %{ %kairo %s --emit=llvm-ir --target=aarch64-linux-musl --cache-dir %t.d/a64 && %FileCheck %s < %t.d/a64/eval_ir.ll %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s --emit=llvm-ir --target=wasm32-wasi --cache-dir %t.d/wasm && %FileCheck %s < %t.d/wasm/eval_ir.ll %}
// RUN: %if sysroot-wasm32-wasi %{ %kairo %s --emit=llvm-ir --target=wasm32-wasi --mfeatures=+simd128 --cache-dir %t.d/simd && %FileCheck %s < %t.d/simd/eval_ir.ll %}
// RUN: %if sysroot-s390x-linux-musl %{ %kairo %s --emit=llvm-ir --target=s390x-linux-musl --cache-dir %t.d/z && %FileCheck %s < %t.d/z/eval_ir.ll %}
//
// An eval value is the same constant on every target: a lane
// division by zero, a rounded quotient, an underflow to zero and an f64
// product, computed by the compiler, land in the object as the same bits
// for x86-64, aarch64, wasm32 with and without simd128 and the big-endian
// s390x. A global initialised from a list literal of constants is
// constant-initialised: its value is in the object, with no run-time
// initialiser.

type F4 = __builtin_f32x4
type U4 = __builtin_u32x4
type D2 = __builtin_f64x2
type Q2 = __builtin_u64x2

eval N: F4 = [1.0, -1.0, 0.3, 1.0e-38]
eval D: F4 = [0.0, 0.0, 3.0, 1.0e10]
eval QUOT: U4 = __builtin_bitcast<U4, F4>(N / D)
eval P: D2 = [0.1, 1.0]
eval M: D2 = [3.0, -0.0]
eval PROD: Q2 = __builtin_bitcast<Q2, D2>(P * M)

// CHECK-DAG: @{{.*}}quot{{.*}} = {{.*}}<4 x i32> <i32 2139095040, i32 -8388608, i32 1036831949, i32 0>
pub var quot: U4 = QUOT

// CHECK-DAG: @{{.*}}prod{{.*}} = {{.*}}<2 x i64> <i64 4599075939470750516, i64 -9223372036854775808>
pub var prod: Q2 = PROD

// CHECK-DAG: @{{.*}}lits{{.*}} = {{.*}}<4 x float> <float 1.000000e+00, float -2.000000e+00, float 5.000000e-01, float 3.000000e+00>
pub var lits: F4 = [1.0, -2.0, 0.5, 3.0]
