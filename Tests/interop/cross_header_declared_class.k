// A class a header only declares is held by pointer and passed to the
// functions the header declares for it; a linked C++ file defines the class.
ffi "c++" import "cross_counter.hh"

import std::io::println

fn main() {
    var unsafe *c = make_counter()
    unsafe bump(c)
    println(f"{unsafe bump(c)}")
    unsafe free_counter(c)
}

// --- lit wiring ---
// RUN: rm -f %t.exe
// RUN: %kairo %s %S/inputs/cross_counter.cpp -I %S/inputs -o %t.exe
// RUN: %t.exe | %FileCheck %s
// CHECK: 2
