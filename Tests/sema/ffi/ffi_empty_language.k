// An empty ffi language string names no language: S064E on an import, a
// declaration and a block alike, each with a fix-it writing "c" in its
// place. Another unknown word gets no fix-it.

ffi "" import "stdlib.h"
ffi "" fn ext_g() -> i32
ffi "" {
    fn ext_h() -> i32
}
ffi "rust" import "stddef.h"
ffi "c" import "string.h"

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } > %t.out
// RUN: %FileCheck %s --input-file=%t.out
// Four errors, three fix-its: none for the `rust` import.
// RUN: grep -c 'error \[' %t.out | grep -x 4
// RUN: grep -c '^fix-it:' %t.out | grep -x 3
// CHECK-DAG: ffi_empty_language.k:5:5: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: fix-it:"{{.*}}ffi_empty_language.k":{5:5-5:7}:"\"c\""
// CHECK-DAG: ffi_empty_language.k:6:1: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: fix-it:"{{.*}}ffi_empty_language.k":{6:5-6:7}:"\"c\""
// CHECK-DAG: ffi_empty_language.k:7:1: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: fix-it:"{{.*}}ffi_empty_language.k":{7:5-7:7}:"\"c\""
// CHECK-DAG: ffi_empty_language.k:10:5: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
