// On mingw-w64 <process.h> (and <pthread.h> through it) and <stdlib.h> declare
// `exit` behind one guard macro. A program that imports either one beside
// std::io and sys::handle builds: os::windows_crt, which looks `exit` up in
// its own header, finds it whichever of the headers was read first.
// (inputs/io_crt_pthread.k)
ffi "c" import "process.h"

import std::io::println
import sys::handle

fn main() -> i32 {
    println("hi")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d %t.exe %t.p.exe
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: %kairo %S/inputs/io_crt_pthread.k --target=x86_64-windows-gnu -o %t.p.exe --cache-dir %t.d 2>&1 | %FileCheck %s --allow-empty
// RUN: test -s %t.exe && test -s %t.p.exe
// CHECK-NOT: {{error|warning}}
