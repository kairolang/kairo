// A kcc link with no Kairo code is clang's link. `-shared -nostdlib` on a C
// object takes no C library, no compiler-rt builtins and no Kairo library, so
// it links against a sysroot that holds none of them (no headers, no
// libraries), and the -### plan of the link names no Kairo library either.
// A link of an object built from Kairo still takes the library, and runs.

fn main() -> i32 { return 7 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d/empty
// RUN: printf 'int f(void) { return 1; }\n' > %t.d/c.c
// RUN: %kcc -c %t.d/c.c -o %t.d/c.o

// An empty sysroot: the link needs nothing from it.
// RUN: %kcc --sysroot=%t.d/empty -shared -nostdlib %t.d/c.o -o %t.d/c.so
// RUN: test -f %t.d/c.so

// The plan, with the default sysroot: no Kairo library after the objects.
// RUN: %kcc -shared -nostdlib %t.d/c.o -o %t.d/plan.so -### 2>&1 | %FileCheck %s --check-prefix=CPLAN
// RUN: %kcc -shared -nodefaultlibs %t.d/c.o -o %t.d/plan.so -### 2>&1 | %FileCheck %s --check-prefix=CPLAN
// CPLAN:     {{^ld(64)?\.lld}} {{.*}}c.o
// CPLAN-NOT: kairo-library

// An object built from Kairo: the plan and the run take the library.
// RUN: %kcc -c %s -o %t.d/k.o
// RUN: %kcc %t.d/k.o -o %t.d/k.exe -### 2>&1 | %FileCheck %s --check-prefix=KPLAN
// KPLAN: {{^ld(64)?\.lld}} {{.*}}k.o {{.*}}'<kairo-library>/*.o'
// RUN: rm -f %t.d/k.exe
// RUN: %kcc %t.d/k.o -o %t.d/k.exe
// RUN: %t.d/k.exe; test $? -eq 7
