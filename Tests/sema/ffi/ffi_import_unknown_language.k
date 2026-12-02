// An ffi import takes a C or a C++ header: the language string is `c` or
// `c++` (any case, `cpp` and `cxx` too). Any other word is S064E, as it is
// on an ffi declaration, and the header still imports as C++ so its names do
// not cascade. An empty string is S064E too, with a fix-it to `c`.

ffi "rust" import "stdio.h"
ffi "cuda" import "stdio.h"
ffi "C" import "stdio.h"
ffi "CPP" import "stdio.h"
ffi "cxx" import "stdio.h"
ffi "" import "stdlib.h"
ffi "rust" fn ext_f() -> i32

fn main() -> i32 {
    return 0
}

// --- lit wiring -----------------------------------------------------------
// RUN: { %kairo %s --type-check-only 2>&1 || true; } | %FileCheck %s --implicit-check-not="error ["
// CHECK-DAG: ffi_import_unknown_language.k:6:5: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: ffi_import_unknown_language.k:7:5: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: ffi_import_unknown_language.k:11:5: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
// CHECK-DAG: fix-it:"{{.*}}ffi_import_unknown_language.k":{11:5-11:7}:"\"c\""
// CHECK-DAG: ffi_import_unknown_language.k:12:1: error [S064E]: unsupported FFI language, expected 'c' or 'c++'
