// --print-ir-exclude=GLOB leaves out of --print-ir the units whose path
// matches it, from a full build that still links; an exclude wins over an
// include. The library's units are named builtin/... and std/..., the
// others relative to the working directory.
// The fixture: main.k imports mid.k, which imports leaf.k.

// --- lit wiring -----------------------------------------------------------
// REQUIRES: default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: printf 'pub fn l() -> i32 { return 1 }\n' > %t.d/leaf.k
// RUN: printf 'import self::leaf\n\npub fn m() -> i32 { return leaf::l() + 1 }\n' > %t.d/mid.k
// RUN: printf 'import self::mid\n\nfn main() -> i32 { return mid::m() }\n' > %t.d/main.k
// RUN: cd %t.d && %kairo main.k --print-ir-exclude='builtin/**' --print-ir-exclude='std/**' -o %t.d/lib > %t.d/lib.txt
// RUN: grep -c "CODEGEN" %t.d/lib.txt | %FileCheck %s --check-prefix=THREE
// RUN: %FileCheck %s --check-prefix=USER --input-file=%t.d/lib.txt
// RUN: test -e %t.d/lib
// THREE: {{^}}3{{$}}
// USER-DAG: CODEGEN {{.*}}: {{.*}}/leaf.k =
// USER-DAG: CODEGEN {{.*}}: {{.*}}/mid.k =
// USER-DAG: CODEGEN {{.*}}: {{.*}}/main.k =
// RUN: cd %t.d && %kairo main.k --print-ir-include='m*.k' --print-ir-exclude='main.k' -o %t.d/both > %t.d/both.txt
// RUN: %FileCheck %s --check-prefix=MID --input-file=%t.d/both.txt
// MID: CODEGEN {{.*}}: {{.*}}/mid.k =
// MID-NOT: CODEGEN
