// The first read of a C++ thread variable runs its initializer, so two calls
// that read it run the initializer whether or not inference runs.
ffi "c++" import "inputs/withheld_effects/calls.hh"

import std::io::println

@no_inline fn cxx_thread_read(n: i32) -> i32 {
    return cxx_first + n
}

fn main() -> i32 {
    cxx_made = 0
    cxx_thread_read(1)
    cxx_thread_read(1)
    println(f"c++ thread storage {cxx_made}")
    return 0
}

// CHECK: c++ thread storage 1

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d && rm -f %t.exe
// RUN: %kairo %s -O2 -finfer-purity -o %t.exe --cache-dir %t.d/infer
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: %kairo %s -O2 -fno-infer-purity -o %t.exe --cache-dir %t.d/off
// RUN: %t.exe | %FileCheck %s
