// The first use of a C++ `thread_local` in each thread runs its initializer,
// so a function that reads one, at file scope or as a static member, has the
// initializer's effects.

ffi "c++" import "inputs/thread_local_effects.hh"

import std::io::println

@no_inline
fn of_file() -> i32 {
    return at_file
}

@no_inline
fn of_member() -> i32 {
    return OfThread::member
}

fn main(argc: i32) -> i32 {
    if argc == 1 {
        of_file()
    } else {
        of_member()
    }

    println(f"initialized {events > 0}")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: clang
// RUN: rm -rf %t.d
// RUN: rm -f %t.exe %t.o2.exe
// RUN: %kairo %s -finfer-purity -O0 -o %t.exe --cache-dir %t.d/o0
// RUN: %t.exe | %FileCheck %s
// RUN: %t.exe 1 | %FileCheck %s
// RUN: %kairo %s -finfer-purity -O2 -o %t.o2.exe --cache-dir %t.d/o2
// RUN: %t.o2.exe | %FileCheck %s
// RUN: %t.o2.exe 1 | %FileCheck %s
// CHECK: initialized true
