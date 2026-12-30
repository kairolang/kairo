// A release ships tools whose LLVM is optimized as one program. build.py writes
// into every tool which LLVM archives it was linked from, and Scripts/release.py
// package refuses a tool linked from the ready ones (build.py --fast-llvm) and
// one that does not say. The text stays through section collection and
// --strip-debug: nothing in the program reads it

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// UNSUPPORTED: system-windows
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 -B %S/inputs/package_refuses_fast_llvm/check.py meta %S/../../../Scripts %t.d/gen
// RUN: %kairo -O3 -fgc-sections --strip-debug %s %t.d/gen/tool_meta.cpp -o %t.d/tool
// RUN: python3 -B %S/inputs/package_refuses_fast_llvm/check.py read %S/../../../Scripts %t.d/tool | %FileCheck %s --check-prefix=READ
// RUN: python3 -B %S/inputs/package_refuses_fast_llvm/check.py read %S/../../../Scripts %s | %FileCheck %s --check-prefix=NONE
// RUN: python3 -B %S/inputs/package_refuses_fast_llvm/check.py package %S/../../../Scripts %t.d 2>&1 | %FileCheck %s
// READ: linked from: fast - build text: True
// NONE: linked from: - build text: False
// CHECK: bitcode: packaged
// CHECK-NEXT: [package] FAIL: {{.*}}kfmt is linked from the ready LLVM archives; build it with build.py --no-fast-llvm
// CHECK-NEXT: fast: stopped
// CHECK-NEXT: [package] FAIL: {{.*}}kals does not say which LLVM archives it is linked from; build it with build.py --no-fast-llvm
// CHECK-NEXT: silent: stopped
// CHECK-NEXT: [package] FAIL: {{.*}}kld does not say which LLVM archives it is linked from; build it with build.py --no-fast-llvm
// CHECK-NEXT: unknown: stopped
// CHECK-NEXT: not-ours: packaged
