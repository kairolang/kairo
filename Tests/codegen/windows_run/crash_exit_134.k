// A crash on Windows ends with status 134, as on every other target: the
// message reaches stderr, nothing after the crash runs, and no abort dialog
// or error report intervenes.

import std::io::println

fn pick(x: i32) -> i32 {
    if x > 0 { return x }
    crash!("pick: x was not positive")
}

fn main() -> i32 {
    println("before")
    pick(0)
    println("after")
    return 0
}

// --- lit wiring ---
// REQUIRES: wine, sysroot-x86_64-windows-gnu
// RUN: rm -rf %t.d %t.exe
// RUN: %kairo %s --target=x86_64-windows-gnu -o %t.exe --cache-dir %t.d
// RUN: %wine %t.exe > %t.out 2> %t.err; test $? -eq 134
// RUN: %FileCheck %s --check-prefix=OUT --match-full-lines < %t.out
// RUN: %FileCheck %s --check-prefix=ERR --match-full-lines < %t.err
// OUT:      before
// OUT-NOT:  after
// ERR:      pick: x was not positive
