// -std= names one language. kcc's C/C++ compiles read the line's standards as
// clang does: the last one wins, and one of the wrong language for an input is
// an error, on C++ for a C standard and on C for a C++ one.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: echo 'int f(void) { return 1; }' > %t.d/a.c
// RUN: echo 'int g() { return 1; }' > %t.d/b.cc

// RUN: { %kcc -std=c11 -c %t.d/b.cc -o %t.d/b.o 2>&1 || true; } | %FileCheck %s --check-prefix=C-ON-CXX
// RUN: { %kcc -std=c11 -c %t.d/a.c %t.d/b.cc 2>&1 || true; } | %FileCheck %s --check-prefix=C-ON-CXX
// RUN: { %kcc -std=c11 -fsyntax-only -x c++ %t.d/a.c 2>&1 || true; } | %FileCheck %s --check-prefix=C-ON-CXX
// C-ON-CXX: error: invalid argument '-std=c11' not allowed with 'C++'
// RUN: not %kcc -std=c11 -c %t.d/b.cc -o %t.d/b.o

// RUN: { %kcc -std=c++20 -c %t.d/a.c -o %t.d/a.o 2>&1 || true; } | %FileCheck %s --check-prefix=CXX-ON-C
// RUN: { %kcc -std=c11 -std=c++20 -c %t.d/a.c -o %t.d/a.o 2>&1 || true; } | %FileCheck %s --check-prefix=CXX-ON-C
// CXX-ON-C: error: invalid argument '-std=c++20' not allowed with 'C'

// The last standard is the one that counts.
// RUN: %kcc -std=c11 -c %t.d/a.c -o %t.d/a.o
// RUN: %kcc -std=c++20 -std=c11 -c %t.d/a.c -o %t.d/a.o
// RUN: %kcc -std=c++17 -std=c11 -c %t.d/a.c -o %t.d/a.o
// RUN: %kcc -std=c11 -std=c++20 -c %t.d/b.cc -o %t.d/b.o
