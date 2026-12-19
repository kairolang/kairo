// A release ships share/kairo/runtimes, where the driver finds the compiler-rt
// sources it compiles into a program's runtime itself: compiler-rt's helpers on
// a bare-metal target, and the soft-float family (f32 and f64 arithmetic,
// comparison, conversions) wherever floats are soft. Staging checks every file
// the driver's lists name, so a release that lacks one does not package.

fn main() -> i32 { return 0 }

// CHECK: missing: []
// CHECK-NEXT: adddf3.c: True
// CHECK-NEXT: mulsf3.c: True
// CHECK-NEXT: comparedf2.c: True
// CHECK-NEXT: truncdfsf2.c: True
// CHECK-NEXT: floatunsidf.c: True
// CHECK-NEXT: fp_mode.c: True
// CHECK-NEXT: floatdidf.c: True
// CHECK-NEXT: fp_lib.h: True
// CHECK-NEXT: fp_add_impl.inc: True
// CHECK-NEXT: fp_compare_impl.inc: True
// CHECK-NEXT: int_lib.h: True

// --- lit wiring -----------------------------------------------------------
// REQUIRES: llvm-runtimes-src
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/runtime_builtins/check.py %S/../../../Scripts %t.d | %FileCheck %s
