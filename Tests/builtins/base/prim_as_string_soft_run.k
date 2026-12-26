// `as string` for f16 and bf16 where the target computes them in software
// (--kernel-mode and -fsoft-float on x86-64, -fsoft-float on i686): the same
// three texts as on a target with registers for them.

// CHECK-NOT: want
// CHECK: prim text: 0 failed, done

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang, sysroot-x86_64-linux-musl, run-x86_64-linux-musl
// REQUIRES: sysroot-i686-linux-musl, run-i686-linux-musl
// RUN: rm -rf %t && mkdir -p %t
// RUN: %kairo %S/prim_as_string_run.k --target=x86_64-linux-musl --kernel-mode -o %t/kernel
// RUN: %t/kernel | %FileCheck %s
// RUN: %kairo %S/prim_as_string_run.k --target=x86_64-linux-musl -fsoft-float -o %t/soft
// RUN: %t/soft | %FileCheck %s
// RUN: %kairo %S/prim_as_string_run.k --target=i686-linux-musl -fsoft-float -o %t/soft32
// RUN: %t/soft32 | %FileCheck %s
