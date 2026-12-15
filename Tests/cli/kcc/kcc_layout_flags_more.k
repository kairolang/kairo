// -fshort-enums and -fpack-struct on a C++ file that includes a Kairo file
// are errors naming the flag, as -fno-rtti is: the Kairo side lays its types
// out without them. The same flags on a C++ file that includes no Kairo file
// are ordinary clang, and the file without them compiles.

fn main() -> i32 { return 0 }

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: { %kcc -fshort-enums -c %S/inputs/use_shapes.cc -o %t.d/a.o 2>&1 || true; } | %FileCheck %s --check-prefix=ENUMS
// ENUMS: error{{.*}}-fshort-enums
// RUN: { %kcc -fpack-struct=2 -c %S/inputs/use_shapes.cc -o %t.d/b.o 2>&1 || true; } | %FileCheck %s --check-prefix=PACK
// PACK: error{{.*}}-fpack-struct
// RUN: %kcc -c %S/inputs/use_shapes.cc -o %t.d/ok.o
// RUN: echo 'int f(void) { return 1; }' > %t.d/plain.cc
// RUN: %kcc -fno-rtti -fshort-enums -fpack-struct=2 -c %t.d/plain.cc -o %t.d/plain.o
