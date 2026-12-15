// A soft-float Arm target compiles without LLVM's unknown-feature warning.
// clang's driver puts +soft-float-abi on the cc1 line of thumbv7m-none-eabi
// and clang's ARM frontend drops it before the backend; Kairo's own reading
// of the subtarget (the contraction default) skips it the same way, so
// nothing is printed. The cc1 line keeps it, with -mfloat-abi soft: the
// float ABI is clang's. The hard-float targets print nothing either.

ffi "c" fn mul_add(a: f32, b: f32, c: f32) -> f32 = a * b + c

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o && mkdir -p %t.d
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv7m-none-eabi -c -o %t.o 2>&1 | %FileCheck %s --allow-empty
// RUN: test -s %t.o
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv7em-none-eabihf -c -o %t.o 2>&1 | %FileCheck %s --allow-empty
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target armv7-linux-gnueabihf -c -o %t.o 2>&1 | %FileCheck %s --allow-empty
// CHECK-NOT: not a recognized feature
// CHECK-NOT: {{warning|error}}
//
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv7m-none-eabi --print-clang-args 2>&1 | %FileCheck %s --check-prefix=CC1 --implicit-check-not='not a recognized feature'
// CC1: clang -cc1 -triple thumbv7m-none-eabi
// CC1-SAME: -target-cpu cortex-m3 -target-feature +soft-float-abi
// CC1-SAME: -mfloat-abi soft
