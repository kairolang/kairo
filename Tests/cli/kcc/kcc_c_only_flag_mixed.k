// A flag clang takes only for C (-Wstrict-prototypes, -Wc++-compat) on a C++
// file that includes a Kairo file is an error naming the flag: it does
// nothing to the C++ file and nothing to the Kairo file. On a C++ file with no
// Kairo include it is ordinary clang, and the file without it compiles.
// inputs/use_shapes.cc includes shapes.k.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: { %kcc -Wstrict-prototypes -c %S/inputs/use_shapes.cc -o %t.d/a.o 2>&1 || true; } | %FileCheck %s --check-prefix=PROTO
// PROTO: error{{.*}}-Wstrict-prototypes
// RUN: { %kcc -Wc++-compat -c %S/inputs/use_shapes.cc -o %t.d/b.o 2>&1 || true; } | %FileCheck %s --check-prefix=COMPAT
// COMPAT: error{{.*}}-Wc++-compat
// RUN: %kcc -c %S/inputs/use_shapes.cc -o %t.d/ok.o
// RUN: echo 'int f(void) { return 1; }' > %t.d/plain.cc
// RUN: %kcc -Wstrict-prototypes -Wc++-compat -c %t.d/plain.cc -o %t.d/plain.o
