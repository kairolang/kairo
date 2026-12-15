// RUN: rm -rf %t.d
// RUN: %kairo %s --emit=llvm-ir --target=x86_64-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --cache-dir %t.d/x64 && %FileCheck %s < %t.d/x64/eval_ir_freestanding.ll
// RUN: %kairo %s --emit=llvm-ir --target=s390x-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --cache-dir %t.d/z && %FileCheck %s < %t.d/z/eval_ir_freestanding.ll
// RUN: %kairo %s --emit=llvm-ir --target=aarch64-none-elf --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --cache-dir %t.d/a64 && %FileCheck %s < %t.d/a64/eval_ir_freestanding.ll
//
// An eval lane value is the same constant on a little-endian and a
// big-endian target, with no C library: division by zero of each
// sign, a rounded quotient and an underflow to zero, computed by the
// compiler in eval bindings and read by run-time globals.

type F4 = __builtin_f32x4
type D2 = __builtin_f64x2

eval N: F4 = [1.0, -1.0, 0.3, 1.0e-38]
eval D: F4 = [0.0, 0.0, 3.0, 1.0e10]
eval P: D2 = [0.1, 4.9406564584124654e-324]
eval M: D2 = [3.0, 0.5]
eval QUOT: F4 = N / D
eval PROD: D2 = P * M

// CHECK-DAG: @{{.*}}quot{{.*}} = {{.*}}global <4 x float> <float +inf, float -inf, float 1.000000e-01, float 0.000000e+00>
pub var quot: F4 = QUOT

// CHECK-DAG: @{{.*}}prod{{.*}} = {{.*}}global <2 x double> <double {{f?}}0x3FD3333333333334, double 0.000000e+00>
pub var prod: D2 = PROD
