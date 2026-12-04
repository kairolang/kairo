// A namespaced non-inline definition in a header belongs to the importing
// TU alone, like a file-scope one: the library's TUs, which import other
// headers and load this one with the whole build's, define none of it.

ffi "c++" import "odr_ns.hpp"

fn main() -> i32 {
    return z::ns_add(z::ns_base, 2)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe; test $? -eq 42
