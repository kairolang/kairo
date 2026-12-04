// A header's non-inline definitions are defined by the TU that imports it,
// and by no other: every TU of the build loads the whole graph's headers,
// and the library's TUs, which import none of odr.hpp, define nothing of it.

ffi "c++" import "odr.hpp"

fn main() -> i32 {
    return odr_add(odr_base, 2)
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && mkdir -p %t.d
// RUN: rm -f %t.exe
// RUN: %kairo %s -o %t.exe --cache-dir %t.d/k
// RUN: %t.exe; test $? -eq 42
