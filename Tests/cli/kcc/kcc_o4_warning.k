// clang says -O4 is equivalent to -O3 for a C or C++ input; kcc says the same.
// A Kairo input keeps -O4 as full LTO and gets no such warning (kairo -O4).

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: echo 'int f(void) { return 1; }' > %t.d/a.c
// RUN: echo 'int g() { return 1; }' > %t.d/b.cc
// RUN: %kcc -O4 -c %t.d/a.c -o %t.d/a.o 2>&1 | %FileCheck %s --check-prefix=C
// C: warning: -O4 is equivalent to -O3
// RUN: %kcc -O4 -c %t.d/b.cc -o %t.d/b.o 2>&1 | %FileCheck %s --check-prefix=CXX
// CXX: warning: -O4 is equivalent to -O3
// RUN: %kcc -O3 -c %t.d/a.c -o %t.d/a3.o 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
// NONE-NOT: warning
// RUN: %kcc -O4 -c %s -o %t.d/k.o 2>&1 | %FileCheck %s --check-prefix=NONE --allow-empty
