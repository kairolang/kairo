// The other half of kcc_panic_set_separate_runs.k: each set is written in the
// other order, the objects are compiled in the other order, and the arms are
// one named error and a bare `catch`, which takes any error the caller does
// not know. The ids themselves are compared too: `sqrt::Bad` has one id in
// app_reversed.k's run, whose C++ calls the module `sqrt_` (math.h declares
// `::sqrt`), and in lib_reversed.k's, whose C++ calls it `sqrt`.
fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %S/inputs/panic_set_separate_runs
// RUN: %kairo app_reversed.k --print-ir-no-deps > %t.d/ir.txt 2>&1
// RUN: %kairo lib_reversed.k --print-ir-no-deps >> %t.d/ir.txt 2>&1
// RUN: %FileCheck %s --check-prefix=ID --input-file=%t.d/ir.txt
// ID:      struct __kairo_tid<{{ ?}}::sqrt_::Bad> {
// ID-NEXT: value = 0x[[ID:[0-9a-f]+]]u;
// ID:      struct __kairo_tid<{{ ?}}::sqrt::Bad> {
// ID-NEXT: value = 0x[[ID]]u;

// RUN: %kcc -c other.k -o %t.d/other.o
// RUN: %kcc -c sqrt.k -o %t.d/sqrt.o
// RUN: %kcc -c lib_reversed.k -o %t.d/lib.o
// RUN: %kcc -c app_reversed.k -o %t.d/app.o
// RUN: %kcc %t.d/other.o %t.d/sqrt.o %t.d/lib.o %t.d/app.o -o %t.d/apart
// RUN: %t.d/apart
