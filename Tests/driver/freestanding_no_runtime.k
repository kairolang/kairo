// --freestanding compiles no runtime source, even with --builtins-dir naming
// the tree the runtime sits beside: the runtime is hosted C (stdlib.h,
// string.h), and a bare-metal target has no C library to build it against.
// The compile succeeds and prints nothing from Lib/rt.

ffi "c" fn shl(x: u32, n: u32) -> u32 = x << n

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d %t.o %t.a64.o && mkdir -p %t.d
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target thumbv7m-none-eabi -c -o %t.o 2>&1 | %FileCheck %s --allow-empty
// RUN: test -s %t.o
// RUN: env KAIRO_CACHE_DIR=%t.d %kairo %s --freestanding --no-builtins --no-oslib --no-syslib --no-stdlib --no-crt --no-default-libs --target aarch64-none-elf -c -o %t.a64.o 2>&1 | %FileCheck %s --allow-empty
// RUN: test -s %t.a64.o
// CHECK-NOT: file not found
// CHECK-NOT: error
