// build.py --reproducible: a compiler that rebuilds itself gets the same
// bytes (Compiler/Spec/SelfHosting.md), so the build id every tool embeds
// takes neither the content nor the directory of the compiler doing the
// build. Without the flag the builder is part of the id. The directory of
// that compiler (its sysroot and clang headers) and a --lib-dir root are
// mapped to fixed names like the checkout's.

// --- lit wiring -----------------------------------------------------------
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: python3 %S/inputs/reproducible_rebuild/check.py %S/../../../build.py %t.d | %FileCheck %s
// CHECK: reproducible: same
// CHECK-NEXT: plain: differs
// CHECK-NEXT: edited source: differs
// CHECK-NEXT: /kairo-root /kairo-src /kairo-toolchain /kairo-lib /kairo-out
