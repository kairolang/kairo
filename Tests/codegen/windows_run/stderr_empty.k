// A program built for x86_64-windows-gnu writes nothing to stderr when it has
// nothing to report: the runtime heap starts once, before main, and silently.

import std::io::println

fn main() -> i32 {
    println("ok")
    return 0
}

// --- lit wiring -----------------------------------------------------------
// REQUIRES: wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t.exe --cache-dir %t.d
// RUN: %wine %t.exe > %t.out 2> %t.err
// RUN: test ! -s %t.err
// RUN: %FileCheck %s --input-file=%t.out
// CHECK: ok
