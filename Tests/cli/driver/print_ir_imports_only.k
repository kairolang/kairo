// --print-ir-imports-only prints the units of the files on the command
// line and of the files they import directly, each with the text plain
// --print-ir prints for it. A file imported only through another import,
// and the library, are not printed, and the run links nothing.
// The fixture: main.k imports mid.k, which imports leaf.k.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'pub fn l() -> i32 { return 1 }\n' > %t.d/leaf.k
// RUN: printf 'import self::leaf\n\npub fn m() -> i32 { return leaf::l() + 1 }\n' > %t.d/mid.k
// RUN: printf 'import self::mid\n\nfn main() -> i32 { return mid::m() }\n' > %t.d/main.k
// RUN: %kairo %t.d/main.k --print-ir -o %t.d/full > %t.d/all.txt
// RUN: %kairo %t.d/main.k --print-ir-imports-only -o %t.d/io > %t.d/io.txt
// RUN: %FileCheck %s --input-file=%t.d/io.txt
// RUN: grep -c "CODEGEN" %t.d/io.txt | %FileCheck %s --check-prefix=COUNT
// RUN: test ! -e %t.d/io
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/mid\.k =*$/,/^\/\/ =*$/p' %t.d/all.txt > %t.d/all.mid
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/mid\.k =*$/,/^\/\/ =*$/p' %t.d/io.txt > %t.d/io.mid
// RUN: cmp %t.d/all.mid %t.d/io.mid
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/main\.k =*$/,/^\/\/ =*$/p' %t.d/all.txt > %t.d/all.main
// RUN: sed -n '/^\/\/ =* CODEGEN [^:]*: .*\/main\.k =*$/,/^\/\/ =*$/p' %t.d/io.txt > %t.d/io.main
// RUN: cmp %t.d/all.main %t.d/io.main
// CHECK-NOT: /leaf.k =
// CHECK-DAG: CODEGEN {{.*}}: {{.*}}/mid.k =
// CHECK-DAG: CODEGEN {{.*}}: {{.*}}/main.k =
// COUNT: {{^}}2{{$}}
