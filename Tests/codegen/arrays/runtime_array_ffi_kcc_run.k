// What `#include "file.k"` shows C++ for an `ffi "c"` function with a
// runtime-array parameter: a pointer, with no length after it and no helper type. A C++
// caller links against the symbol the Kairo file builds on its own.

fn main() -> i32 {
    return 0
}

// --- lit wiring ---
// REQUIRES: kcc, default-sysroot
// RUN: rm -rf %t.d && mkdir -p %t.d && cd %t.d
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %S/inputs/runtime_array_ffi_kcc/host.cc -o %t.d/host.o
// RUN: env KAIRO_NO_CACHE=0 %kcc -c %S/inputs/runtime_array_ffi_kcc/words.k -o %t.d/words.o
// RUN: env KAIRO_NO_CACHE=0 %kcc %t.d/host.o %t.d/words.o -o %t.d/main
// RUN: %t.d/main
