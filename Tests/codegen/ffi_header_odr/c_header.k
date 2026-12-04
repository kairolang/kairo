// An `ffi "c"` header's non-inline definitions, reached inside the
// extern "C" block the import wraps the header in, belong to the importing
// TU alone.

ffi "c" import "odr_c.h"

fn main() -> i32 {
    return odr_c_add(odr_c_base, 2)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe; test $? -eq 42
