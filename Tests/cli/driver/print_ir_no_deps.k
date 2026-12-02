// --print-ir-no-deps prints the units of the files on the command line
// only, each with the text plain --print-ir prints for it. The units they
// import are checked but get no backend work, and the run links nothing:
// its objects are not a program, so -o is not written.
// The fixture: main.k imports mid.k, which imports leaf.k.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'pub fn l() -> i32 { return 1 }\n' > %t.d/leaf.k
// RUN: printf 'import self::leaf\n\npub fn m() -> i32 { return leaf::l() + 1 }\n' > %t.d/mid.k
// RUN: printf 'import self::mid\n\nfn main() -> i32 { return mid::m() }\n' > %t.d/main.k
// RUN: %kairo %t.d/main.k --print-ir -o %t.d/full > %t.d/all.txt
// RUN: %kairo %t.d/main.k --print-ir-no-deps -o %t.d/nd > %t.d/nd.txt
// RUN: %FileCheck %s --input-file=%t.d/nd.txt
// RUN: test ! -e %t.d/nd
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/main\.k =*$/,/^\/\/ =*$/p' %t.d/all.txt > %t.d/all.main
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/main\.k =*$/,/^\/\/ =*$/p' %t.d/nd.txt > %t.d/nd.main
// RUN: cmp %t.d/all.main %t.d/nd.main
// CHECK: CODEGEN {{.*}}: {{.*}}/main.k =
// CHECK-NOT: CODEGEN
