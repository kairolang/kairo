// The first --kairo-lib run builds the Kairo library before the program, in
// one process. The program's own type check still reads the C++ headers that
// build parsed, here <coroutine>, which builtin includes: an empty library
// cache gives the same program as a filled one.
//
// REQUIRES: default-sysroot
// RUN: rm -rf %t.c && rm -f %t.exe
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.c %kairo %s --kairo-lib -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -f %t.exe
// RUN: env KAIRO_NO_CACHE=0 env KAIRO_CACHE_DIR=%t.c %kairo %s --kairo-lib -o %t.exe
// RUN: %t.exe | %FileCheck %s
// RUN: rm -rf %t.c

ffi "c++" import "coroutine"

import std::io::println

fn main() -> i32 {
    var h: cxx::std::coroutine_handle<i32>
    // CHECK: empty handle: true
    println(f"empty handle: {h.address() == &null}")
    return 0
}
