// kcc takes every word after `--` as an input, as clang's driver does, in
// both driver modes. Under clang-cl it is how an absolute POSIX path is
// written: a macOS home path alone reads as the /U option.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, sysroot-x86_64-windows-msvc
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'int add(int a, int b) { return a + b; }\n' > %t.d/a.c
// RUN: %kcc --driver-mode=cl --target=x86_64-pc-windows-msvc -Xkairo --freestanding /nologo /c /Fo%t.d/cl.obj -- %t.d/a.c 2>&1 | %FileCheck %s --allow-empty
// RUN: od -An -tx1 -N2 %t.d/cl.obj | %FileCheck %s --check-prefix=COFF
// RUN: %kcc --target=x86_64-pc-windows-msvc -Xkairo --freestanding -c -o %t.d/gnu.o -- %t.d/a.c 2>&1 | %FileCheck %s --allow-empty
// RUN: od -An -tx1 -N2 %t.d/gnu.o | %FileCheck %s --check-prefix=COFF

// CHECK-NOT: error
// COFF: 64 86
